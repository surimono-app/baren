#if !os(WASI)
import BarenParagraph
import Foundation

// Paragraphs share a word cache across all pages. Only paragraphs which
// fail pretolerance need measurements for possible hyphenated spellings.
struct NativeArticleParagraph {
    typealias Source = NativeArticleInput.Paragraph

    struct Token {
        let index, boundary: Int
        let actual: Bool
        let factor: Int?
        var fixedSpace = false
        var isSpace: Bool { factor != nil }

        func glue(_ shaper: NativeArticleShaper) -> TeXGlue {
            guard let factor else { return .init() }
            let emSpace = shaper[index].spaceSP, sf = Int64(factor)
            if fixedSpace { return .init(widthSP: emSpace) }
            return .init(widthSP: emSpace + (sf >= 2000 ? emSpace / 3 : 0),
                         stretch: .init(amountSP: (emSpace / 2) * sf / 1000),
                         shrink: .init(amountSP: (emSpace / 3) * 1000 / sf))
        }
    }

    struct Placement {
        let token: Token
        let x: Int64
    }

    struct Line {
        let height, depth: Int64
        let runs: [Placement]
    }

    // At a possible break, XeTeX measures each piece on its own.
    // When the line is packed, consecutive pieces are shaped together.
    private struct Fragment {
        let measured: [Int]
        let spellings: [Int]
    }

    // Each span is a single style run. Two adjacent spans can belong
    // to the same word. The style change alone never allows a break.
    private struct Span {
        let leading: [[Token]]
        let token: Token
        let original: NativeArticleInput.Item
        var endsWithHyphen = false
        var slices: [Fragment] = []
        var hyphen: Int?
    }

    private struct Part {
        let span: Int?
        let offset: Int
        let segment: LineSegment
        let leading: [Token]
    }

    let source: Source
    private let shaper: NativeArticleShaper
    private var spans: [Span] = []
    private var trailing: [[Token]] = []
    private var chosen: [Line]?
    private var splitCount = 0

    init(_ paragraph: Source, shaper: NativeArticleShaper) throws {
        source = paragraph
        self.shaper = shaper
        var gaps: [[Token]] = []
        for item in paragraph.items {
            let id = try shaper.register(item.font, item.text)
            let token = Token(index: id, boundary: item.boundary, actual: item.actualText,
                              factor: item.spaceFactor, fixedSpace: item.font.face.typewriter)
            if token.isSpace {
                // TeXXeT allows a break at a direction marker followed
                // by glue, in addition to any break before the marker.
                if gaps.last?.last?.boundary != token.boundary { gaps.append([]) }
                gaps[gaps.count - 1].append(token)
            } else {
                spans.append(Span(leading: gaps, token: token, original: item))
                gaps = []
            }
        }
        let wordCount = spans.indices.filter { $0 == 0 || !spans[$0].leading.isEmpty }.count
        trailing = gaps
        splitCount = gaps.count + spans.reduce(0) { $0 + max(0, $1.leading.count - 1) }
        if breakBeforeFirstGap { splitCount += 1 }
        guard wordCount <= 1024, spans.count + splitCount <= 4096 else {
            throw BarenError("Invalid or oversized native paragraph")
        }
        // The standard article format enables XeTeX dash breaks even
        // in a font whose hyphen character is disabled.
        var breaksInWord = 0
        for i in spans.indices {
            if !spans[i].leading.isEmpty { breaksInWord = 0 }
            guard !spans[i].original.isRTL else { continue }
            let item = spans[i].original
            let raw = Array(item.text.utf8)
            var points: [Int] = []
            var offset = 0, boundary = false
            for scalar in item.text.unicodeScalars {
                offset += scalar.utf8.count
                let dash = scalar == "–" || scalar == "—"
                let hyphen = scalar == "-" && !item.font.face.typewriter
                if offset < raw.count {
                    if dash || hyphen { points.append(offset) }
                } else {
                    boundary = dash || hyphen
                }
            }
            breaksInWord += points.count + (boundary ? 1 : 0)
            guard breaksInWord <= 32 else { throw BarenError("Too many native hyphenation points") }
            if boundary && !continues(after: i) {
                splitCount += 1
                guard spans.count + splitCount <= 4096 else { throw BarenError("Too many native segments") }
            }
            spans[i].endsWithHyphen = boundary
            if !points.isEmpty { try split(i, raw: raw, at: points, automatic: false) }
        }
    }

    private func continues(after index: Int) -> Bool {
        index + 1 < spans.count && spans[index + 1].leading.isEmpty
    }

    private var firstIndent: Int64 { source.outerBaseline == nil ? source.indent : 0 }

    // A control space can start an indented paragraph. Even a zero-width
    // indent box gives TeX an opportunity to break at the following glue.
    private var breakBeforeFirstGap: Bool {
        guard let gap = (spans.first?.leading ?? trailing).first?.first else { return false }
        return source.indented || gap.boundary != 0
    }

    private func parts() -> [Part] {
        var result: [Part] = []

        // At the very start of a line with no breakpoint, include the
        // spaces in the first box. Elsewhere a break discards the glue.
        func metrics(_ gaps: [Token]) -> (width: Int64, flex: LineElasticity, glue: TeXGlue, rest: [TeXGlue]) {
            guard result.isEmpty else {
                return (0, .init(), gaps.first?.glue(shaper) ?? .init(), gaps.dropFirst().map { $0.glue(shaper) })
            }
            var width = firstIndent
            var flex = LineElasticity()
            for token in gaps {
                let glue = token.glue(shaper)
                width += glue.widthSP
                flex.add(glue)
            }
            return (width, flex, .init(), [])
        }

        // Record a breakpoint with no ink. If a line ends here, it
        // retains the glue on the near side of this boundary. If the
        // break was earlier, discard through to the next visible span.
        func boundary(_ gaps: [Token] = []) {
            let m = metrics(gaps)
            let segment = LineSegment(widthSP: m.width, leading: m.glue, internalGlue: m.flex,
                                      additionalLeading: m.rest, discardableAtLineStart: !result.isEmpty)
            result.append(Part(span: nil, offset: 0, segment: segment, leading: gaps))
        }
        if breakBeforeFirstGap { boundary() }
        for (spanIndex, span) in spans.enumerated() {
            for gaps in span.leading.dropLast() { boundary(gaps) }
            let gaps = span.leading.last ?? []
            let m = metrics(gaps)
            let continues = continues(after: spanIndex)
            let penalty: Int64 = span.endsWithHyphen ? 50 : (continues ? 10_000 : 0)
            let hyphen: Int64? = span.endsWithHyphen ? 0 : nil
            let last = max(1, span.slices.count)
            for i in 0..<last {
                // Breaking sums separate fragments. Only a chosen
                // automatic break needs a standalone hyphen.
                let width = span.slices.isEmpty ? shaper[span.token.index].widthSP
                    : span.slices[i].measured.reduce(Int64(0)) { $0 + shaper[$1].widthSP }
                let split = i + 1 < last
                let extra = span.hyphen.map { shaper[$0].widthSP } ?? 0
                let segment = LineSegment(widthSP: width + (i == 0 ? m.width : 0),
                                          leading: i == 0 ? m.glue : .init(), internalGlue: i == 0 ? m.flex : .init(),
                                          additionalLeading: i == 0 ? m.rest : [], penalty: split ? 50 : penalty,
                                          hyphenWidthSP: split ? extra : hyphen,
                                          automaticHyphen: split && span.hyphen != nil)
                result.append(Part(span: spanIndex, offset: i, segment: segment, leading: i == 0 ? gaps : []))
            }
            // A word-final dash offers a flagged discretionary, then a
            // separate unflagged break at the glue or paragraph end.
            if span.endsWithHyphen && !continues { boundary() }
        }
        for gaps in trailing { boundary(gaps) }
        return result
    }

    private var lineSettings: LineBreakSettings {
        var settings = LineBreakSettings()
        if source.outerBaseline != nil {
            settings.tolerance = 9_999
            settings.emergencyStretchSP = source.emergencyStretch
        }
        return settings
    }

    mutating func prepare() throws {
        if spans.isEmpty && trailing.isEmpty {
            chosen = [Line(height: 0, depth: 0, runs: [])]
            return
        }
        let ordinary = parts()
        if let first = try TeXLineBreaker.firstPass(ordinary.map(\.segment), measureSP: source.width,
                                                    settings: lineSettings) {
            chosen = try pack(ordinary, first)
            return
        }
        // TeX starts at the first character with a nonzero lowercase
        // code after glue. Keep any skipped prefix in the shaped word.
        for i in spans.indices where !spans[i].leading.isEmpty && !continues(after: i) && spans[i].slices.isEmpty {
            let item = spans[i].original
            // A fontspec script or language selects font features. It
            // does not set a TeX hyphenation language.
            // A direction node directly after a native word blocks
            // XeTeX's pattern pass, even when its span is empty.
            guard !item.isRTL, !item.followedByDirection, !item.font.face.typewriter else { continue }
            // A final discretionary blocks pattern matching even if
            // there is no following fragment in this word.
            let scalars = item.text.unicodeScalars
            guard let last = scalars.last, last != "-", last != "–", last != "—" else { continue }
            let leading = scalars.prefix {
                XeCharacterFormat.latex.caseCode(Int($0.value), upper: false) == 0
            }
            // Keep non-ASCII letters in the word and in the two minima.
            // The bundled plain English patterns contain no apostrophe,
            // so it counts as one letter without matching a pattern.
            let start = String(leading).utf8.count
            let length = item.text.utf8.count
            var end = length, offset = start
            var offsets = [start]
            var name: [UInt8] = []
            for scalar in scalars.dropFirst(leading.count) {
                let code = XeCharacterFormat.latex.caseCode(Int(scalar.value), upper: false)
                if code == 0 {
                    end = offset
                    break
                }
                // The article format scans at most 63 UTF-16 units.
                // Keep any remaining letters in the last piece.
                guard name.count + scalar.utf16.count <= 63 else { break }
                if scalar.utf16.count == 2 {
                    name.append(39)
                    offsets.append(-1) // never split a surrogate pair
                }
                offset += scalar.utf8.count
                name.append((97...122).contains(code) ? UInt8(code) : 39)
                offsets.append(offset)
            }
            guard !name.isEmpty else { continue }
            let positions = TeXHyphenator.americanEnglish.positions(in: String(decoding: name, as: UTF8.self))
            let points = positions.map { offsets[$0] }.filter { $0 > 0 }
            if !points.isEmpty || start > 0 || end < length {
                try split(i, raw: Array(item.text.utf8), at: points, automatic: true,
                          separate: [start, end])
            }
        }
    }

    private mutating func split(_ i: Int, raw: [UInt8], at points: [Int], automatic: Bool,
                                separate: [Int] = []) throws {
        splitCount += points.count
        guard points.count <= 32, spans.count + splitCount <= 4096 else {
            throw BarenError("Too many native hyphenation points")
        }
        let font = spans[i].original.font
        let stops = [0] + points + [raw.count]
        let last = stops.count - 1
        if automatic && !points.isEmpty { spans[i].hyphen = try shaper.register(font, "-") }
        for start in 0..<last {
            // XeTeX measures any leading and trailing nonletters as
            // separate nodes, even when there is no pattern break.
            // Those boundaries do not themselves allow a line break.
            let lo = stops[start], hi = stops[start+1]
            let edges = [lo] + separate.filter { lo < $0 && $0 < hi } + [hi]
            let measured = try zip(edges, edges.dropFirst()).map { a, b in
                try shaper.register(font, String(decoding: raw[a..<b], as: UTF8.self))
            }
            // Each entry is the spelling from this break to a later
            // one, including the hyphen if that entry ends a line.
            var spellings: [Int] = []
            for end in (start+1)...last {
                var text = String(decoding: raw[stops[start]..<stops[end]], as: UTF8.self)
                if automatic && end < last { text += "-" }
                spellings.append(try shaper.register(font, text))
            }
            spans[i].slices.append(.init(measured: measured, spellings: spellings))
        }
    }

    func lines() throws -> [Line] {
        if let chosen { return chosen }
        let all = parts()
        // The first pass already failed on the original word widths.
        // Repeating it with fragment widths would use different metrics.
        var later = lineSettings
        later.pretolerance = -1
        let breaks = try TeXLineBreaker.breakLines(all.map(\.segment), measureSP: source.width, settings: later)
        return try pack(all, breaks)
    }

    private func pack(_ parts: [Part], _ breaks: ParagraphBreaks) throws -> [Line] {
        var start = 0
        var lines: [Line] = []
        for line in breaks.lines {
            guard line.end > start, line.end <= parts.count else { throw BarenError("Invalid native break") }
            var tokens: [Token] = []
            var index = start
            var keepGlue = start == 0
            while index < line.end {
                let part = parts[index]
                if keepGlue { tokens += part.leading }
                guard let spanIndex = part.span else {
                    index += 1
                    continue
                }
                let span = spans[spanIndex]
                var next = index + 1
                while next < line.end && parts[next].span == spanIndex { next += 1 }
                if span.slices.isEmpty {
                    tokens.append(span.token)
                } else {
                    let spelling = span.slices[part.offset].spellings[next - index - 1]
                    tokens.append(Token(index: spelling, boundary: span.token.boundary,
                                        actual: span.original.actualText, factor: nil))
                }
                keepGlue = true
                index = next
            }
            lines.append(try place(tokens, indent: start == 0 ? firstIndent : 0, final: line.end == parts.count))
            start = line.end
        }
        guard start == parts.count else { throw BarenError("Incomplete native paragraph") }
        return lines
    }

    private func place(_ stream: [Token], indent: Int64, final: Bool) throws -> Line {
        var elasticity = LineElasticity()
        var natural = indent
        for token in stream {
            if token.isSpace {
                let gap = token.glue(shaper)
                natural += gap.widthSP
                elasticity.add(gap)
            } else {
                natural += shaper[token.index].widthSP
            }
        }
        if final { elasticity.add(LineBreakSettings().lastLineFill) }
        var adjustment = LineGlueAdjustment(shortfallSP: source.width - natural, elasticity: elasticity)
        var x = indent, height: Int64 = 0, depth: Int64 = 0
        var placements: [Placement] = []
        var positioned: [(Token, Int64)] = []
        for token in stream {
            let width = try token.isSpace ? adjustment.width(of: token.glue(shaper)) : shaper[token.index].widthSP
            positioned.append((token, width))
        }

        // TeXXeT reverses a delimited span on each line, after choosing
        // breaks. HarfBuzz has already handled the text inside each run.
        var start = 0
        while start < positioned.count {
            let group = positioned[start].0.boundary
            var end = start + 1
            while end < positioned.count && positioned[end].0.boundary == group { end += 1 }
            for i in start..<end {
                let (token, advance) = positioned[group.isMultiple(of: 2) ? i : end - (i - start) - 1]
                if !token.isSpace {
                    let metrics = shaper[token.index]
                    height = max(height, metrics.heightSP)
                    depth = max(depth, metrics.depthSP)
                    placements.append(.init(token: token, x: x))
                }
                x += advance
            }
            start = end
        }
        return .init(height: height, depth: depth, runs: placements)
    }
}
#endif
