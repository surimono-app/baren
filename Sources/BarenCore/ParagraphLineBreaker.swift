import BarenParagraph

/// Translate the retained paragraph material for the TeX and ragged
/// breakers, then realize only the selected discretionary alternatives.
/// The page builder owns the vertical consequences of the chosen lines.
struct ParagraphLineBreaker {
    let storedBoxes: LayoutBoxStore
    let penalties: PagePenalties

    // TeX represents a truly empty list by nil. A non-nil reference must
    // still resolve when the list is measured, packed or used for spacing.
    func discretionaryPart(_ id: Int?) throws -> ParagraphWord? {
        guard let id else { return nil }
        guard let part = storedBoxes[id] else { throw BarenError("Missing discretionary list material") }
        return part
    }

    func materialize(_ words: inout [ParagraphWord], at selected: [Int],
                     size: Int64, fontProfile: BarenFontProfile, includeHyphens: Bool = false) throws -> [Int] {
        let ends = try coalesceUnbrokenPieces(&words, at: selected, fontProfile: fontProfile, includeHyphens: includeHyphens)
        if words.contains(where: { $0.discretionary != nil }) {
            try realizeDiscretionaries(&words, at: ends, size: size)
        }
        return ends
    }

    // Keep a whole unbroken word in one searchable SVG/PDF text run. Only
    // join pieces of the same original text fragment; retain macro origins,
    // links and font changes at their boundaries.
    private func coalesceUnbrokenPieces(_ words: inout [ParagraphWord], at ends: [Int],
                                        fontProfile: BarenFontProfile, includeHyphens: Bool) throws -> [Int] {
        guard words.contains(where: { $0.isAutomaticHyphen }) else { return ends }
        var merged: [ParagraphWord] = []
        var lineEnds: [Int] = []
        var start = 0
        for end in ends {
            for i in start..<end {
                let next = words[i]
                guard i > start && words[i-1].isAutomaticHyphen else { merged.append(next); continue }
                var current = merged.removeLast()
                for (partIndex, part) in next.fragments.enumerated() {
                    if let last = current.fragments.last, !last.text.isEmpty, !part.text.isEmpty,
                       (fontProfile == .computerModern && next.prefixWidth != nil
                        ? partIndex == 0 : last.source == part.source),
                       isSameLink(last.link, part.link), last.font == part.font,
                       last.size == part.size, last.role == part.role {
                        let n = current.fragments.count-1
                        if fontProfile == .computerModern {
                            let offset = current.fragments[n].text.utf8.count
                            if (last.origins.last?.point ?? last.source) != part.source {
                                current.fragments[n].origins.append((offset: offset, point: part.source))
                            }
                            current.fragments[n].origins += part.origins.map { (offset: offset+$0.offset, point: $0.point) }
                        }
                        current.fragments[n].text += part.text
                        current.fragments[n].width += part.width
                    } else { current.fragments.append(part) }
                }
                if fontProfile == .computerModern {
                    current.width = 0
                    for n in current.fragments.indices {
                        var fragment = current.fragments[n]
                        if !fragment.text.isEmpty {
                            let selected = try StockTextFace.select(fragment.font, at: fragment.size)
                            let shaped = try selected.shape(fragment.text, at: fragment.size)
                            fragment.width = shaped.width
                            fragment.stockTail = shaped.glyphs.last
                            current.fragments[n] = fragment
                        }
                        current.width += fragment.width
                    }
                } else { current.width += next.width }
                current.height = max(current.height, next.height)
                current.depth = max(current.depth, next.depth)
                current.isAutomaticHyphen = next.isAutomaticHyphen
                current.hyphenAtBreak = next.hyphenAtBreak
                current.lineBreakExtra = next.lineBreakExtra
                current.lineBreakStarred = next.lineBreakStarred
                current.breakPenalty = next.breakPenalty
                current.endsWithExplicitPenalty = next.endsWithExplicitPenalty
                merged.append(current)
            }
            if includeHyphens, end > start, words[end - 1].isAutomaticHyphen {
                try includeHyphen(in: &merged[merged.count - 1])
            } else if end < words.count, end > start, fontProfile == .computerModern,
                      words[end - 1].hyphenAdjustment != nil {
                try applyHyphenKern(to: &merged[merged.count - 1])
            }
            lineEnds.append(merged.count)
            start = end
        }
        words = merged
        return lineEnds
    }

    /// Materialize just the spelling inside one word. A prefix can end
    /// at a discretionary even though it is the last piece of this slice.
    func spelling(_ pieces: ArraySlice<ParagraphWord>) throws -> ParagraphWord {
        if pieces.count == 1, let only = pieces.first, !only.isAutomaticHyphen { return only }
        var parts = Array(pieces)
        _ = try coalesceUnbrokenPieces(&parts, at: [parts.count], fontProfile: .computerModern, includeHyphens: true)
        guard parts.count == 1 else { throw BarenError("Invalid hyphenated spelling") }
        return parts[0]
    }

    // A selected hyphen contributes to the right edge and to the font
    // expansion of the line. Keep it with the prefix for TFM pair kerns.
    private func includeHyphen(in word: inout ParagraphWord) throws {
        guard let hyphen = word.hyphenAtBreak, var last = word.fragments.last,
              !last.text.isEmpty, last.font == hyphen.font, last.size == hyphen.size else {
            throw BarenError("Missing automatic hyphen spelling")
        }
        let face = try StockTextFace.select(last.font, at: last.size)
        word.width -= last.width
        last.text += hyphen.text
        let shaped = try face.shape(last.text, at: last.size)
        last.width = shaped.width
        last.stockTail = shaped.glyphs.last
        word.width += last.width
        word.fragments[word.fragments.count - 1] = last
        // isAutomaticHyphen still supplies the interline broken penalty.
        word.hyphenAtBreak = nil
    }

    // The breaker shaped the pre-break spelling with its hyphen. Rejoin
    // just the selected prefix (possibly after a previous cut in this word)
    // before computing the kern. Keep the hyphen's own advance unchanged.
    private func applyHyphenKern(to word: inout ParagraphWord) throws {
        guard word.isAutomaticHyphen, let hyphen = word.hyphenAtBreak,
              let last = word.fragments.last, !last.text.isEmpty else { return }
        let face = try StockTextFace.select(last.font, at: last.size)
        let joined = try face.shape(last.text + hyphen.text, at: last.size)
        let kern = joined.width - last.width - hyphen.width
        if kern != 0 {
            word.fragments.append(Fragment(explicitKern: true, text: "", source: hyphen.source,
                                           link: nil, size: hyphen.size, width: kern))
            word.width += kern
        }
    }

    // Materialise only the alternatives selected by the paragraph breaker.
    // Kept material supplies line height/depth as well as advance and ink.
    private func realizeDiscretionaries(_ words: inout [ParagraphWord], at ends: [Int], size: Int64) throws {
        let breaks = Set(ends.dropLast())
        for i in words.indices {
            if i > 0, breaks.contains(i),
               let post = try discretionaryPart(words[i - 1].discretionary?.after) {
                // A nonempty post-list precedes the original continuation, so
                // leading glue that would otherwise be discarded is retained.
                guard let point = words[i].fragments.first?.source else {
                    throw BarenError("Missing continuation after discretionary break")
                }
                let glues = [words[i].leadingGlue] + words[i].additionalLeading
                let retained = glues.map { Fragment(flexGlue: $0, text: "", source: point, link: nil, size: size, width: $0.widthSP) }
                if !post.packedSpans.isEmpty || !words[i].packedSpans.isEmpty {
                    let offset = post.fragments.count + retained.count
                    var ends: [Int: Int] = [:]
                    for (start, box) in post.packedSpans { ends[start] = start + box.count }
                    for (start, box) in words[i].packedSpans {
                        ends[offset + start] = offset + start + box.count
                    }
                    words[i].displayBoxEnds = ends
                }
                words[i].fragments = post.fragments + retained + words[i].fragments
                words[i].width += post.width + glues.reduce(0) { $0 + $1.widthSP }
                words[i].height = max(words[i].height, post.height)
                words[i].depth = max(words[i].depth, post.depth)
                words[i].emptyDiscardableSegment = false
            }
            guard let disc = words[i].discretionary,
                  let part = try discretionaryPart(breaks.contains(i + 1) ? disc.before : disc.replacement) else {
                continue
            }
            words[i].recordDisplayBoxes(in: part, startingAt: words[i].fragments.count)
            words[i].fragments += part.fragments
            words[i].width += part.width
            words[i].height = max(words[i].height, part.height)
            words[i].depth = max(words[i].depth, part.depth)
        }
    }

    func segments(for words: [ParagraphWord]) throws -> [LineSegment] {
        try words.map { word in
            var internalGlue = LineElasticity()
            for fragment in word.fragments { fragment.addElasticity(to: &internalGlue) }
            var natural = word.prefixWidth ?? word.width
            var penalty = word.hyphenAtBreak == nil ? word.breakPenalty : penalties.hyphen
            var preWidth = word.hyphenAdjustment ?? word.hyphenAtBreak?.width
            var postWidth: Int64?
            if let lists = word.discretionary {
                let replacement = try discretionaryPart(lists.replacement)?.width ?? 0
                natural += replacement
                preWidth = (try discretionaryPart(lists.before)?.width ?? 0) - replacement
                postWidth = try discretionaryPart(lists.after)?.width
                penalty = lists.before == nil ? penalties.explicitHyphen : penalties.hyphen
            }
            var segment = LineSegment(widthSP: natural, leading: word.leadingGlue, internalGlue: internalGlue,
                                      additionalLeading: word.additionalLeading, penalty: penalty,
                                      hyphenWidthSP: preWidth, postBreakWidthSP: postWidth,
                                      automaticHyphen: word.isAutomaticHyphen, discretionaryStart: word.discretionaryStart,
                                      discardableAtLineStart: word.isDiscardableAtLineStart)
            if internalGlue != LineElasticity() {
                segment.hasFixedMathEdges = word.fragments.allSatisfy {
                    !$0.hasElasticity || ($0.flexGlue == nil && $0.fixedInlineMath != nil)
                }
            }
            return segment
        }
    }

    // Minimum squared unused width, no final-line penalty. Overlong single words
    // remain visible with diagnostics. This is a bounded ragged-right profile.
    func raggedBreaks(for words: [ParagraphWord], measure: Int64) throws -> [Int] {
        guard !words.isEmpty else { return [] }
        // The quadratic scan needs four scalars. Reading fragments and source
        // positions in this loop drags several cache lines through each candidate.
        struct Candidate {
            let width, gap, penalty, hyphenWidth: Int64
        }
        let candidates = words.map { word in
            Candidate(width: word.width, gap: word.gapBefore,
                      penalty: word.hyphenAtBreak == nil ? word.breakPenalty : penalties.hyphen,
                      hyphenWidth: word.hyphenAtBreak?.width ?? 0)
        }
        var cost = Array(repeating: Double.infinity, count: words.count + 1)
        var next = Array(repeating: 0, count: words.count)
        cost[words.count] = 0
        for i in words.indices.reversed() {
            try JobDeadline.check()
            var occupied: Int64 = 0
            var found = false
            for j in i..<min(words.count, i + 512) {
                let point = candidates[j]
                let breakPenalty = point.penalty
                occupied += point.width + (j == i ? 0 : point.gap)
                if occupied > measure, found { break }
                let final = j + 1 == words.count
                if !final, breakPenalty >= PageBreakCost.forbidden { continue }
                let width = occupied + (final ? 0 : point.hyphenWidth)
                let rest = Double(measure - width) / Double(scaledPointsPerPoint)
                let overflow = width > measure
                var demerits = overflow ? 1.0e12 + rest * rest : (final ? 0 : rest * rest)
                if !final, abs(breakPenalty) < PageBreakCost.forbidden {
                    // TeX adds p squared for a discouraged horizontal break
                    // and subtracts it for an encouraged one.
                    demerits += Double(breakPenalty * abs(breakPenalty))
                }
                let candidate = demerits + cost[j + 1]
                if candidate <= cost[i] { cost[i] = candidate; next[i] = j + 1 }
                found = true
                if !final, breakPenalty <= -PageBreakCost.forbidden { break }
            }
            if next[i] == 0 { throw BarenError("Unbreakable paragraph segment exceeds 512 words") }
        }
        var result: [Int] = []
        var i = 0
        while i < words.count { i = next[i]; result.append(i) }
        return result
    }
}
