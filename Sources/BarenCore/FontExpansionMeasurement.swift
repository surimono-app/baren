import BarenParagraph

/// One shaped run of a single physical autoexpand font. A font kern affects
/// line selection and the expansion ratio, but stays at its original width
/// during substitution. Explicit kerns belong outside this run.
struct FontExpansionMeasurement {
    struct Placement {
        let glyph: StockTextGlyph
        let rate: Int64
        let advanceSP: Int64
    }

    private let font: FontExpansion
    private let entries: [(glyph: StockTextGlyph, weight: Int64)]
    let capacity: LineExpansionCapacity

    // pdfTeX round_xn_over_d rounds ties away from zero, including kerns.
    private static func weighted(_ value: Int64, by factor: Int64) -> Int64 {
        let magnitude = (abs(value) * factor + 500) / 1000
        return value < 0 ? -magnitude : magnitude
    }

    init(_ glyphs: [StockTextGlyph], in instance: FontInstance, font: FontExpansion,
         codes: [ExpansionCharacter: Int], interruptedKerns: Set<Int> = []) throws {
        guard (1...100).contains(font.step), (0...1000).contains(font.stretch),
              (0...500).contains(font.shrink), font.stretch + font.shrink > 0,
              font.stretch.isMultiple(of: font.step), font.shrink.isMultiple(of: font.step),
              glyphs.count <= 250_000 else { throw BarenError("Invalid font expansion measurement") }
        var entries: [(StockTextGlyph, Int64)] = []
        var stretch: Int64 = 0
        var shrink: Int64 = 0
        entries.reserveCapacity(glyphs.count)
        var offset = 0
        for (index, glyph) in glyphs.enumerated() {
            try JobDeadline.check()
            let weight = Int64(codes[ExpansionCharacter(font: instance, slot: glyph.slot)] ?? 1000)
            guard (0...1000).contains(weight), (0...1_073_741_823).contains(glyph.width),
                  (-1_073_741_823...1_073_741_823).contains(glyph.kernAfter) else {
                throw BarenError("Invalid expanded glyph metrics")
            }
            entries.append((glyph, weight))
            // First expand the original TFM dimension, then weight the
            // difference. A half-sp tie makes the two limits asymmetric.
            func measure(_ width: Int64) {
                let upper = Self.weighted(width, by: 1000 + Int64(font.stretch))
                let lower = Self.weighted(width, by: 1000 - Int64(font.shrink))
                stretch += Self.weighted(upper - width, by: weight)
                shrink += Self.weighted(width - lower, by: weight)
            }
            measure(glyph.width)
            // Only a kern between adjacent glyphs of this font participates.
            if !interruptedKerns.isEmpty { offset += glyph.text.utf8.count }
            if glyph.kernAfter != 0 && index + 1 < glyphs.count && !interruptedKerns.contains(offset) {
                measure(glyph.kernAfter)
            }
        }
        self.font = font
        self.entries = entries
        capacity = .init(stretchSP: stretch, shrinkSP: shrink)
    }

    /// Called for normal-order glue. Infinite stretch or shrink takes
    /// precedence over font adjustment in the corresponding direction.
    static func ratio(shortfallSP: Int64, capacity: LineExpansionCapacity) throws -> Int64 {
        let available = shortfallSP < 0 ? capacity.shrinkSP : capacity.stretchSP
        guard shortfallSP != 0, available > 0 else { return 0 }
        // divide_scaled rejects a divisor >= max_integer div 10 before
        // multiplying the remainder by ten for each successive digit.
        guard available < Int64(Int32.max) / 10 else { throw BarenError("Font expansion capacity too large") }
        if shortfallSP >= available { return 1000 }
        if shortfallSP <= -available { return -1000 }
        let magnitude = (abs(shortfallSP) * 1000 + available / 2) / available
        return shortfallSP < 0 ? -magnitude : magnitude
    }

    // Quantize the integer request in the same order for substitution
    // and margin scoring. Parameters have already been checked by the
    // expansion table and the measurement of this run.
    static func rate(ratio: Int64, weight: Int64, font: FontExpansion) -> Int64 {
        let step = Int64(font.step)
        let limit = Int64(ratio < 0 ? font.shrink : font.stretch)
        let request = (abs(ratio) * weight * limit + 500_000) / 1_000_000
        return ((request + step / 2) / step) * (ratio < 0 ? -step : step)
    }

    func placements(ratio: Int64) throws -> [Placement] {
        guard (-1000...1000).contains(ratio) else { throw BarenError("Invalid font expansion ratio") }
        return try entries.map { glyph, weight in
            try JobDeadline.check()
            let rate = Self.rate(ratio: ratio, weight: weight, font: font)
            let width = Self.weighted(glyph.width, by: 1000 + rate)
            guard width <= 1_073_741_823 else { throw BarenError("Expanded glyph is too wide") }
            return Placement(glyph: glyph, rate: rate, advanceSP: width)
        }
    }
}
