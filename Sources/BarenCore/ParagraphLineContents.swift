import BarenParagraph

/// Words that remain after a line break. The first line keeps its initial
/// material. Later lines discard leading break nodes and the glue before the
/// first retained word. Keep the original indices for packed spans and marks.
struct ParagraphLineContents {
    let words: ArraySlice<ParagraphWord>
    let isFinal: Bool
    private let emptyLinePenalty: Int64?
    private var retainsFinalFill: Bool { isFinal && !words.isEmpty }

    init(_ paragraph: [ParagraphWord], in range: Range<Int>) {
        var first = range.lowerBound
        if first > 0 {
            while first < range.upperBound && paragraph[first].isDiscardableAtLineStart { first += 1 }
        }
        words = paragraph[first..<range.upperBound]
        isFinal = range.upperBound == paragraph.count
        // A line between two chosen penalties can consist entirely of
        // discardables. TeX keeps the breakpoint itself before rightskip.
        if first == range.upperBound, !range.isEmpty, !isFinal, paragraph[first - 1].endsWithExplicitPenalty {
            emptyLinePenalty = paragraph[first - 1].breakPenalty
        } else {
            emptyLinePenalty = nil
        }
    }

    /// Natural extent of the retained material, without the paragraph skips.
    var naturalWidth: Int64 {
        var width: Int64 = 0
        for i in words.indices {
            width += words[i].width
            if i > words.startIndex {
                width += words[i].gapBefore
                for glue in words[i].additionalLeading { width += glue.widthSP }
            }
        }
        return width
    }

    /// A TFM boundary kern advances the pen but is not a visible node.
    /// Stop at the last packed box, whose full width counts even when
    /// its contents end with a kern. Unpacking restores the inner nodes.
    func boundaryKernBeforeDisplay() throws -> Int64 {
        for word in words.reversed() {
            let start = word.lastBoxEnd
            for fragment in word.fragments.dropFirst(start).reversed() {
                if fragment.explicitKern || fragment.italicCorrectionKern || fragment.horizontalPenalty != nil ||
                    fragment.hasNoDisplayEdge || fragment.breakPlaceholder != nil || fragment.mark != nil ||
                    fragment.inhibitsJapaneseGlue || fragment.verticalAdjustment != nil ||
                    (fragment.flexGlue != nil && fragment.leader == nil) { continue }
                guard !fragment.text.isEmpty, fragment.encoded == nil, fragment.japanese == nil else { return 0 }
                let face = try StockTextFace.select(fragment.font, at: fragment.size)
                guard face.metrics.rightBoundaryCharacter != nil else { return 0 }
                // A run rebuilt during hyphenation may have no cached tail.
                let last = try fragment.stockTail ?? face.shape(fragment.text, at: fragment.size).glyphs.last
                guard let last else { return 0 }
                return try face.rightBoundaryKern(after: last.slot, at: fragment.size)
            }
            if start > 0 { return 0 }
        }
        return 0
    }

    /// For an adjusted Roman line, the painted width includes rightskip
    /// and parfillskip. The display decision instead uses the natural end
    /// of the last visible node, including the initial negative margin kern.
    /// DisplayParagraph adds the two text quads from the current font.
    func widthBeforeDisplay(margins: RomanMarginPacking, indent: Int64,
                            leftSkip: TeXGlue, boundaryKern: Int64, hasZeroIndent: Bool) -> Int64 {
        let maximum: Int64 = 1_073_741_823
        let growing = margins.shortfall > 0
        let part = margins.elasticity.dominant(stretching: growing)
        let adjusting = margins.shortfall != 0 && part.available != 0
        var variable = false
        var x = indent - margins.left
        var end = -maximum
        func observe(_ glue: TeXGlue) {
            let component = growing ? glue.stretch : glue.shrink
            if adjusting && component.amountSP != 0 && component.order == part.order { variable = true }
        }
        func add(_ glue: TeXGlue) {
            observe(glue)
            x += glue.widthSP
        }
        add(leftSkip)
        if hasZeroIndent {
            if variable || x >= maximum { return maximum }
            end = x
        }
        for i in words.indices {
            let word = words[i]
            if i > words.startIndex {
                // The scan for predisplaysize visits actual glue nodes.
                // Implicit inter-kanji spacing affects packing only.
                word.forEachLeadingGlue { glue, implicit in
                    if !implicit { add(glue) }
                }
            }
            // A packed box is one visible node, even when its contents
            // end with a kern or consist entirely of whitespace.
            var packedEnd = 0
            for (index, fragment) in word.fragments.enumerated() {
                if let end = word.displayBoxEnd(at: index) { packedEnd = end }
                let start = x
                x += fragment.width
                if let glue = fragment.flexGlue { observe(glue) }
                if index >= packedEnd, fragment.isInlineMathBoundary,
                   let formula = fragment.formula, let edge = formula.box.displayEdge {
                    let spaces = formula.box.inlineGlues
                    for space in spaces.prefix(edge.glueCount) { observe(space.glue) }
                    if variable { return maximum }
                    end = start + formula.surround + edge.widthSP
                    if end >= maximum { return maximum }
                    for space in spaces.dropFirst(edge.glueCount) { observe(space.glue) }
                    continue
                }
                if let formula = fragment.formula {
                    for space in formula.box.inlineGlues { observe(space.glue) }
                }
                if index < packedEnd {
                    if index + 1 != packedEnd { continue }
                } else if fragment.hasNoDisplayEdge ||
                            (!fragment.hasTextGlyph && !fragment.paragraphIndent && !fragment.isRule &&
                             !fragment.isEmptyBox && fragment.leader == nil && fragment.fixedInlineMath == nil) {
                    continue
                }
                // TeX intentionally avoids relying on rounded glue_set
                // positions. Only a later visible node makes this decisive.
                if variable || x >= maximum { return maximum }
                end = x
            }
        }
        return end - boundaryKern
    }

    /// The last line updates the observable TeX badness before page building.
    /// Include internal glue, even in math, with the same skip order as hpack.
    func finalPackingBadness(width: Int64, settings: LineBreakSettings) throws -> Int64 {
        let packing = try finalPacking(width: width, settings: settings)
        return try packing.elasticity.packingBadness(shortfallSP: packing.shortfall, hasNodes: true)
    }

    func finalPacking(width: Int64, settings: LineBreakSettings) throws -> RomanMarginPacking {
        guard isFinal else { throw BarenError("Expected the last line of a paragraph") }
        let fill = retainsFinalFill ? settings.lastLineFill : TeXGlue()
        let natural = settings.left.widthSP + settings.right.widthSP + fill.widthSP + naturalWidth
        var elasticity = LineElasticity()
        elasticity.add(settings.left)
        elasticity.add(settings.right)
        elasticity.add(fill)
        for i in words.indices {
            if i > words.startIndex {
                elasticity.add(words[i].leadingGlue)
                for glue in words[i].additionalLeading { elasticity.add(glue) }
            }
            for fragment in words[i].fragments { fragment.addElasticity(to: &elasticity) }
        }
        return RomanMarginPacking(left: 0, right: 0, shortfall: width - natural, elasticity: elasticity)
    }

    // Retain the unadjusted horizontal nodes before drawing turns glue into
    // absolute gaps. A later unhbox must be able to change the glue ratio,
    // inspect/remove the real tail, and detach a nested box with its own list.
    // Math conversion, discretionary alternatives, Japanese boundaries and
    // migrated vertical material require additional node metadata; those
    // packed lines keep their existing explicit unpacking boundary.
    func unadjustedNodes(settings: LineBreakSettings, size: Int64, fallbackSource: SourcePoint?) -> ParagraphWord? {
        let first = words.startIndex, end = words.endIndex
        guard first < end || emptyLinePenalty != nil || isFinal,
              let point = words.lazy.compactMap({ $0.fragments.first?.source }).first
                ?? fallbackSource else { return nil }
        var raw = ParagraphWord()
        func appendGlue(_ glue: TeXGlue) {
            raw.fragments.append(Fragment(flexGlue: glue, text: "", source: point,
                                          link: nil, size: size, width: glue.widthSP))
            raw.width += glue.widthSP
        }
        if settings.left != TeXGlue() { appendGlue(settings.left) }
        for i in first..<end {
            let original = words[i]
            // The old paragraph representation does not retain termination
            // surgery for a direct glue-only tail. Do not expose that glue
            // as though it survived TeX's paragraph-end replacement.
            if isFinal, i + 1 == end, !original.endsWithExplicitPenalty,
               original.fragments.last?.flexGlue != nil,
               !original.endsInPackedBox {
                return nil
            }
            guard !original.hasUnretainedLeadingMaterial, !original.leadingEndsInKern,
                  original.japaneseBoundary == nil, !original.hasUnboxedJapanese,
                  original.retainedJapaneseTail == nil, original.trailingMathOffAfterDiscretionary == nil,
                  original.verticalAdjustments.isEmpty, !original.endsWithMathPenalty else { return nil }
            if i > first {
                if original.hasLeadingGap {
                    appendGlue(original.leadingGlue)
                }
                for glue in original.additionalLeading { appendGlue(glue) }
            }
            raw.height = max(raw.height, original.height)
            raw.depth = max(raw.depth, original.depth)
            raw.boxNestingDepth = max(raw.boxNestingDepth, original.boxNestingDepth)
            var offset = 0
            while offset < original.fragments.count {
                if let span = original.packedSpans[offset] {
                    guard span.count > 0, offset + span.count <= original.fragments.count else { return nil }
                    raw.packedSpans[raw.fragments.count] = span
                    for fragment in original.fragments[offset ..< offset + span.count] {
                        raw.fragments.append(fragment)
                        raw.width += fragment.width
                    }
                    offset += span.count
                    continue
                }
                let fragment = original.fragments[offset]
                offset += 1
                guard fragment.verticalAdjustment == nil, fragment.japanese == nil,
                      !fragment.endsJapaneseBox, !fragment.isInlineMathBoundary,
                      fragment.formula == nil else { return nil }
                switch fragment.mark {
                case .enlargement?, .footnote?, .float?, .pageMark?: return nil
                default: break
                }
                // Empty breaker segments are not TeX kern nodes. A real
                // zero-width kern, indent, glue, or whatsit must survive.
                if fragment.text.isEmpty, fragment.width == 0, !fragment.explicitKern,
                   !fragment.paragraphIndent, fragment.flexGlue == nil,
                   fragment.horizontalPenalty == nil, fragment.verticalRule == nil,
                   fragment.encodedGlyph == nil, fragment.leader == nil, fragment.mark == nil { continue }
                if let prefix = original.leaderPrefixExtents[offset - 1] {
                    raw.leaderPrefixExtents[raw.fragments.count] = prefix
                }
                raw.fragments.append(fragment)
                raw.width += fragment.width
            }
            // TeX retains a penalty chosen for the break just before
            // rightskip. Only discardable nodes on the next line are lost.
            if original.endsWithExplicitPenalty {
                raw.fragments.append(Fragment(horizontalPenalty: original.breakPenalty,
                    text: "", source: point, link: nil, size: size, width: 0))
            }
        }
        if let emptyLinePenalty {
            raw.fragments.append(Fragment(horizontalPenalty: emptyLinePenalty,
                text: "", source: point, link: nil, size: size, width: 0))
        }
        if retainsFinalFill {
            raw.fragments.append(Fragment(horizontalPenalty: 10_000,
                text: "", source: point, link: nil, size: size, width: 0))
            appendGlue(settings.lastLineFill)
        }
        // TeX appends rightskip even when its width and elasticity are zero.
        appendGlue(settings.right)
        return raw
    }
}
