import BarenParagraph

/// One unit for a paragraph break. A word can hold a packed box, an
/// explicit discretionary or only discardable material.
struct ParagraphWord: Sendable {
    struct Language: Equatable {
        var id = 0
        var leftMinimum = 2
        var rightMinimum = 3
        init() {}
        init(_ parameters: ParagraphParameters) {
            id = parameters.languageID
            leftMinimum = Int(min(63, max(1, parameters.leftHyphenMinimum)))
            rightMinimum = Int(min(63, max(1, parameters.rightHyphenMinimum)))
        }
    }

    struct PackedSpan: Sendable {
        let count: Int
        let height: Int64
        let depth: Int64
        let raw: ParagraphWord?
        let material: Int?
        let boxHeight: Int64?
        let boxDepth: Int64?
        let shift: Int64
        // Offsets are relative to this packed box. Nested boxes own their rules;
        // only direct children inherit this box's later height/depth edits.
        let runningRules: [Int: (height: Int64?, depth: Int64?)]
        // A box in a discretionary replacement is still one box for tail
        // observations, but TeX does not let lastbox detach it from that list.
        var isDiscretionaryReplacement = false
        // pdfTeX looks inside horizontal lists for margin glyphs, but a
        // vertical box is an opaque node even when its ink was flattened.
        var isVertical = false
    }

    // A following glue node can introduce a paragraph breakpoint and move a
    // kern or mathoff width to the discardable side of that breakpoint. Keep
    // just the information needed to undo the split if \unskip removes the glue.
    enum GlueBreakOrigin {
        case word
        case japaneseMetric
        indirect case explicitKern(Fragment)
        case mathSurround(InlineFormula)
        case afterDiscretionary
        case leadingKern
        case mathOff(hadWidth: Bool, wasEmpty: Bool)
    }

    var glueBreakOrigin: GlueBreakOrigin?
    var verticalAdjustments: [Int] = []
    // A nested box stays indivisible when the enclosing hbox is unpacked.
    // The fragment range also preserves dimensions explicitly assigned to it.
    var packedSpans: [Int: PackedSpan] = [:]

    // Once a discretionary is chosen, the box positions used to
    // measure the line can differ from those of the original word.
    // Keep the DVI driver's original box metadata separate.
    var displayBoxEnds: [Int: Int]?

    func displayBoxEnd(at index: Int) -> Int? {
        if let displayBoxEnds { return displayBoxEnds[index] }
        guard let span = packedSpans[index] else { return nil }
        return index + span.count
    }

    var lastBoxEnd: Int {
        if let displayBoxEnds { return displayBoxEnds.values.max() ?? 0 }
        return packedSpans.reduce(0) { max($0, $1.key + $1.value.count) }
    }

    mutating func recordDisplayBoxes(in part: ParagraphWord, startingAt offset: Int) {
        guard !part.packedSpans.isEmpty else { return }
        if displayBoxEnds == nil {
            displayBoxEnds = [:]
            for (start, box) in packedSpans { displayBoxEnds?[start] = start + box.count }
        }
        for (start, box) in part.packedSpans {
            displayBoxEnds?[offset + start] = offset + start + box.count
        }
    }

    // Only the vbox that owns a running rule can change its painted
    // width. Its balancing kern and stored advance remain as packed.
    var runningWidths: [Int: (height: Int64, depth: Int64)] = [:]
    // Only the insertion's own list can be unboxed during column packing.
    // A node index identifies its first rendered fragment without guessing
    // from y coordinates, which may repeat or decrease after a kern.
    var insertionStarts: [Int: Int] = [:]
    // Prefix extents belong to this list, never to a copied/unboxed fragment.
    // A directly appended leader can then be removed without rescanning it.
    var leaderPrefixExtents: [Int: (height: Int64, depth: Int64)] = [:]
    var boxNestingDepth = 0
    var japaneseBoundary: JapaneseParagraphBoundary?
    enum ImplicitKanjiGlue {
        case none, leading, lastAdditional
    }
    var implicitKanjiGlue = ImplicitKanjiGlue.none
    var lineBreakExtra: TeXGlue?
    var lineBreakStarred = false
    var endsWithExplicitPenalty = false
    var endsWithMathPenalty = false
    var retainedJapaneseTail: JapaneseParagraphTail?
    var hasUnboxedJapanese = false
    var sealsJapaneseBox = false
    var prefixWidth: Int64? = nil
    var discretionaryStart: DiscretionaryStartWidths? = nil
    var hyphenAdjustment: Int64? = nil
    var breakPenalty: Int64 = 0
    // The shaped fragment remains intact when copying and rejoining words.
    @PendingMaterial var hyphenAtBreak: Fragment?
    var discretionary: DiscretionaryLists?
    var emptyDiscardableSegment = false
    var trailingMathOffAfterDiscretionary: Int64?
    // A run of explicit kerns after glue can be peeled back one node at
    // a time. Their widths alone do not distinguish a zero kern from glue.
    private(set) var leadingKernCount = 0
    var leadingEndsInKern: Bool { leadingKernCount != 0 }

    mutating func appendLeadingKern(_ width: Int64) throws {
        guard additionalLeading.count < 8192 else { throw BarenError("Too many adjacent horizontal kerns") }
        additionalLeading.append(TeXGlue(widthSP: width))
        leadingKernCount += 1
    }

    mutating func takeLeadingKern() throws -> TeXGlue {
        guard leadingKernCount > 0, additionalLeading.count >= leadingKernCount else {
            throw BarenError("Missing horizontal kern material")
        }
        leadingKernCount -= 1
        return additionalLeading.removeLast()
    }

    var fragments: [Fragment] = []

    // A completed measurement no longer appends to this buffer. Avoid
    // retaining the unused tail of every geometrically grown array for
    // the lifetime of the job. Leave small buffers and close fits alone.
    mutating func trimMeasuredFragments() {
        let unused = fragments.capacity - fragments.count
        guard fragments.count >= 8, unused >= 5 else { return }
        var packed: [Fragment] = []
        packed.reserveCapacity(fragments.count)
        packed.append(contentsOf: fragments)
        fragments = packed
    }
    var additionalLeading: [TeXGlue] = []
    // Some older paragraph paths encode kern or math boundary nodes in the
    // same array as glue. Do not claim an unpackable list after that loss.
    var hasUnretainedLeadingMaterial = false
    var gapBefore: Int64 = 0
    var gapStretch: Int64 = 0
    var gapShrink: Int64 = 0
    // Even an interword glue with all dimensions zero is a real node.
    // Retain its presence when a paragraph line is later unpacked.
    var hasLeadingInterwordGlue = false
    var isAutomaticHyphen = false
    var language = Language()

    var isDiscardableAtLineStart: Bool {
        discretionary == nil && (emptyDiscardableSegment || (fragments.count == 1 && fragments[0].formula?.discardableTail == true))
    }

    mutating func takeClosingMathSurround() -> Int64 {
        guard let last = fragments.last, !last.endsJapaneseBox,
              let formula = last.formula, formula.closingSurround != 0 else { return 0 }
        let amount = formula.closingSurround
        let index = fragments.count - 1
        fragments[index].width -= amount
        fragments[index].formula = InlineFormula(formula.box, surround: formula.surround, discardableTail: formula.discardableTail)
        width -= amount
        return amount
    }

    var leadingGlue: TeXGlue {
        TeXGlue(widthSP: gapBefore, stretch: .init(amountSP: gapStretch), shrink: .init(amountSP: gapShrink))
    }

    /// Ordinary kanjiskip can use the leading slot. Higher orders get
    /// their own entry at the end of the Japanese spacing pass. Both
    /// participate in line breaking and packing.
    func forEachLeadingGlue(_ visit: (TeXGlue, _ implicit: Bool) throws -> Void) rethrows {
        try visit(leadingGlue, implicitKanjiGlue == .leading)
        for i in additionalLeading.indices {
            try visit(additionalLeading[i], implicitKanjiGlue == .lastAdditional && i + 1 == additionalLeading.endIndex)
        }
    }

    var hasLeadingGap: Bool { hasLeadingInterwordGlue || leadingGlue != TeXGlue() }
    mutating func clearLeadingGap() {
        gapBefore = 0
        gapStretch = 0
        gapShrink = 0
        hasLeadingInterwordGlue = false
    }

    var trailingGlue: TeXGlue? {
        if let last = fragments.last {
            guard let glue = last.flexGlue, !endsInPackedBox else { return nil }
            return glue
        }
        if leadingEndsInKern { return nil }
        return additionalLeading.last ?? (hasLeadingGap ? leadingGlue : nil)
    }
    var height: Int64 = 0
    var depth: Int64 = 0
    var width: Int64 = 0
}

extension ParagraphWord.PackedSpan {
    func remappingWrites(_ replacements: [Int: Int]) -> Self {
        guard !replacements.isEmpty else { return self }
        return Self(count: count, height: height, depth: depth, raw: raw?.remappingWrites(replacements), material: material,
                    boxHeight: boxHeight, boxDepth: boxDepth, shift: shift, runningRules: runningRules,
                    isDiscretionaryReplacement: isDiscretionaryReplacement, isVertical: isVertical)
    }
}

extension ParagraphWord {
    /// Keep the realized spacing between fragments. The gap may be negative
    /// after a kern. Repacking a captured line must not stretch the glue again.
    mutating func appendFixed(_ fragment: Fragment, at x: Int64, gapSize: Int64) {
        let gap = x - width
        if gap != 0 {
            fragments.append(Fragment(text: "", source: fragment.source, link: nil, size: gapSize, width: gap))
        }
        var fixed = fragment
        fixed.flexGlue = nil
        fragments.append(fixed)
        width = x + fixed.width
    }

    mutating func retainTrailingBreak(from original: ParagraphWord, isFinalPiece: Bool) {
        // A penalty after the word does not prevent a discretionary break
        // inside its letters. It still follows the final reconstructed
        // piece, including a forced break and its vertical adjustment.
        breakPenalty = isFinalPiece ? original.breakPenalty : 0
        endsWithExplicitPenalty = isFinalPiece && original.endsWithExplicitPenalty
        lineBreakExtra = isFinalPiece ? original.lineBreakExtra : nil
        lineBreakStarred = isFinalPiece && original.lineBreakStarred
    }

    func remappingWrites(_ replacements: [Int: Int]) -> ParagraphWord {
        guard !replacements.isEmpty else { return self }
        var copy = self
        for index in copy.fragments.indices {
            copy.fragments[index].remapDeferredOperations(replacements)
        }
        for (index, span) in packedSpans { copy.packedSpans[index] = span.remappingWrites(replacements) }
        return copy
    }
}
