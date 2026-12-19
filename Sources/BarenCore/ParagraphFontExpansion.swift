import BarenParagraph

struct FontExpansionTable {
    var fonts: [FontInstance: FontExpansion] = [:]
    var codes: [ExpansionCharacter: Int] = [:]
}

/// Measure once per fragment before selecting lines. Only the chosen
/// lines get physical glyphs. The original word indices remain valid
/// until discretionary material is realized by the caller.
struct ParagraphFontExpansion {
    private let runs: [[FontExpansionMeasurement?]]
    let capacities: [LineExpansionCapacity]
    let stretchSteps: Int64
    let shrinkSteps: Int64

    private struct Limits {
        var step = 0
        var stretch = 0
        var shrink = 0

        mutating func accept(_ spec: FontExpansion) throws {
            guard step == 0 || step == spec.step else {
                throw BarenError("Different steps of font expansion in one paragraph")
            }
            guard (stretch == 0 || spec.stretch == 0 || stretch == spec.stretch),
                  (shrink == 0 || spec.shrink == 0 || shrink == spec.shrink) else {
                throw BarenError("Different limits of font expansion in one paragraph")
            }
            step = spec.step
            stretch = max(stretch, spec.stretch)
            shrink = max(shrink, spec.shrink)
        }
    }

    init?(_ words: [ParagraphWord], table: FontExpansionTable, scoring: Bool) throws {
        guard !table.fonts.isEmpty else { return nil }
        var runs: [[FontExpansionMeasurement?]] = []
        var capacities: [LineExpansionCapacity] = []
        var limits = Limits()
        var active = false
        for word in words {
            try JobDeadline.check()
            var line: [FontExpansionMeasurement?] = []
            var stretch: Int64 = 0, shrink: Int64 = 0
            // hpack substitutes characters in this list only. The
            // flattened ink of a child box is already at its final size.
            var packedUntil = 0
            for (index, fragment) in word.fragments.enumerated() {
                try JobDeadline.check()
                if let span = word.packedSpans[index] {
                    let remaining = word.fragments.count - index
                    guard index >= packedUntil, span.isValidParagraphBox(remaining: remaining) else {
                        throw BarenError("Unsupported packed material in font expansion")
                    }
                    packedUntil = index + span.count
                }
                if index < packedUntil { line.append(nil); continue }
                if fragment.isRule || fragment.isFixedParagraphSpacing { line.append(nil); continue }
                if let font = fragment.singleMathSymbolFont {
                    guard table.fonts[font] == nil else {
                        throw EngineDiagnostic(point: fragment.source, reason: "Font expansion of math symbols is unsupported")
                    }
                    line.append(nil)
                    continue
                }
                guard fragment.formula == nil, fragment.encodedGlyph == nil, fragment.japanese == nil,
                      fragment.expandedGlyphs == nil, !fragment.text.isEmpty else {
                    throw EngineDiagnostic(point: fragment.source, reason: "Font expansion requires ordinary text")
                }
                let face = try StockTextFace.select(fragment.font, at: fragment.size)
                let instance = FontInstance(name: face.name, size: fragment.size)
                guard let spec = table.fonts[instance] else { line.append(nil); continue }
                guard try StockT1Metric.supportsExpansion(face.name) ||
                        (face.name.hasPrefix("cm") && StockTextFace.catalog.get()[face.name] != nil) else {
                    throw EngineDiagnostic(point: fragment.source, reason: "Unsupported expanded font " + face.name)
                }
                let shaped = try face.shape(fragment.text, at: fragment.size)
                guard shaped.width == fragment.width else {
                    throw EngineDiagnostic(point: fragment.source, reason: "Unretained font kern in expanded text")
                }
                let run = try FontExpansionMeasurement(shaped.glyphs, in: instance, font: spec, codes: table.codes)
                if scoring { try limits.accept(spec) }
                stretch += run.capacity.stretchSP
                shrink += run.capacity.shrinkSP
                active = true
                line.append(run)
            }
            guard (0...1_073_741_823).contains(stretch), (0...1_073_741_823).contains(shrink) else {
                throw BarenError("Font expansion outside word capacity limits")
            }
            runs.append(line)
            capacities.append(.init(stretchSP: stretch, shrinkSP: shrink))
        }
        guard active else { return nil }
        self.runs = runs
        self.capacities = capacities
        stretchSteps = limits.step == 0 ? 0 : Int64(limits.stretch / limits.step)
        shrinkSteps = limits.step == 0 ? 0 : Int64(limits.shrink / limits.step)
    }

    func apply(to words: inout [ParagraphWord], lines: [BrokenLine],
               packing: [RomanMarginPacking]) throws -> [RomanMarginPacking] {
        guard lines.count == packing.count, words.count == runs.count,
              lines.last?.end == words.count else { throw BarenError("Inconsistent expanded paragraph") }
        var start = 0
        var result = packing
        for (index, line) in lines.enumerated() {
            try JobDeadline.check()
            guard start < line.end, line.end <= words.count else { throw BarenError("Invalid expanded line") }
            let range = start..<line.end
            start = line.end
            let box = packing[index]
            let shortfall = box.shortfall
            let glue = box.elasticity.dominant(stretching: shortfall > 0)
            guard shortfall != 0, glue.order == 0 else { continue }
            let stretch = capacities[range].reduce(0) { $0 + $1.stretchSP }
            let shrink = capacities[range].reduce(0) { $0 + $1.shrinkSP }
            guard (shortfall > 0 ? stretch : shrink) > 0 else { continue }
            let ratio = try FontExpansionMeasurement.ratio(shortfallSP: shortfall,
                capacity: .init(stretchSP: stretch, shrinkSP: shrink))
            // A nonzero request rounding to zero can reuse a previous
            // hpack's glue state. Without glue the glyph positions are fixed.
            guard ratio != 0 || glue.available == 0 else {
                throw BarenError("Font expansion with an indeterminate glue setting")
            }
            var residual = shortfall
            var expanded = false
            for i in range {
                guard words[i].fragments.count == runs[i].count else {
                    throw BarenError("Invalid expanded word")
                }
                for (j, run) in runs[i].enumerated() {
                    guard let run else { continue }
                    let glyphs = try run.placements(ratio: ratio)
                    guard glyphs.contains(where: { $0.rate != 0 }) else { continue }
                    // In pdfTeX the left glyph has already been
                    // substituted when the pair kern is visited. Keep
                    // that kern intact, even though it affected capacity.
                    let delta = glyphs.reduce(Int64(0)) { $0 + $1.advanceSP - $1.glyph.width }
                    expanded = true
                    words[i].fragments[j].expandedGlyphs = glyphs
                    words[i].fragments[j].width += delta
                    words[i].width += delta
                    residual -= delta
                }
            }
            result[index] = RomanMarginPacking(left: box.left, right: box.right, shortfall: residual,
                                              elasticity: box.elasticity, hasExpandedGlyphs: expanded)
        }
        return result
    }
}
