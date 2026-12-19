// Paragraphs are flattened for painting. A packed span still denotes
// exactly one box for line breaking and expansion, but pdfTeX follows
// its child list when looking for a protruding character.
extension ParagraphWord.PackedSpan {
    func isValidParagraphBox(remaining: Int) -> Bool {
        isOpaqueVerticalBox(remaining: remaining) || horizontalContents(remaining: remaining) != nil
    }

    func isOpaqueVerticalBox(remaining: Int) -> Bool {
        isVertical && !isDiscretionaryReplacement && count > 0 && count <= remaining
    }

    func horizontalContents(remaining: Int) -> ParagraphWord? {
        guard !isVertical, !isDiscretionaryReplacement, count > 0, count <= remaining else { return nil }
        return raw
    }
}

extension Fragment {
    // A single math symbol uses the symbol font selected by the math
    // list. Its advance and any expansion settings belong to that font,
    // not to the surrounding text.
    var singleMathSymbolFont: FontInstance? {
        guard isInlineMathBoundary, singleMathCharacter, let formula,
              formula.surround == 0, formula.closingSurround == 0,
              formula.box.runs.count == 1, let run = formula.box.runs.first,
              formula.box.rules.isEmpty, formula.box.inlineGlues.isEmpty,
              width == run.advanceSP, run.xSP == 0, run.ySP == 0 else { return nil }
        guard let name = run.texFont, run.texSlot != nil else { return nil }
        guard name == "cmsy10" || name == "cmsy7" || name == "cmsy5" else { return nil }
        return FontInstance(name: name, size: run.sizeSP)
    }

    var isFixedParagraphSpacing: Bool {
        guard text.isEmpty, formula == nil, flexGlue == nil else { return false }
        // A float migrates with its line. It contributes no width or
        // character, but its marker must survive until drawFragment.
        if case .float? = mark { return width == 0 }
        if breakPlaceholder != nil { return width == 0 && mark == nil }
        // These nodes stay in the paint list or migrate below the line.
        // They supply neither an edge character nor expandable width.
        if verticalAdjustment != nil || mark != nil {
            guard width == 0, encodedGlyph == nil, japanese == nil, leader == nil,
                  link == nil else { return false }
            // A running link borrows height and depth from the finished
            // line. Its boundary is a whatsit with zero horizontal width.
            if case .pdfLink? = mark { return verticalAdjustment == nil }
            guard verticalRule == nil else { return false }
            if verticalAdjustment != nil { return mark == nil }
            if case .color? = mark { return true }
            if case .write? = mark { return true }
            if case .savePosition? = mark { return true }
            return false
        }
        return explicitKern || (paragraphIndent && width >= 0)
    }
}

extension RomanParagraphMargins {
    static func supportsLineMaterial(_ word: ParagraphWord) -> Bool {
        var end = 0
        for (index, fragment) in word.fragments.enumerated() {
            if let span = word.packedSpans[index] {
                let remaining = word.fragments.count - index
                guard index >= end, span.isValidParagraphBox(remaining: remaining) else {
                    return false
                }
                end = index + span.count
            }
            if index < end {
                guard !fragment.hasElasticity else { return false }
                continue
            }
            if fragment.isFixedParagraphSpacing || fragment.singleMathSymbolFont != nil { continue }
            guard fragment.encodedGlyph == nil, fragment.japanese == nil,
                  fragment.mark == nil, fragment.link == nil, fragment.flexGlue == nil,
                  fragment.leader == nil, !fragment.explicitKern, !fragment.paragraphIndent,
                  fragment.shiftedBaselineSP == 0 else { return false }
            if fragment.isRule {
                guard fragment.text.isEmpty else { return false }
            } else if fragment.formula != nil || fragment.text.isEmpty {
                return false
            }
        }
        return true
    }

    static func edgeCharacters(in word: ParagraphWord, startingAt offset: Int) throws -> (Fragment?, Fragment?) {
        if word.packedSpans.isEmpty, !word.fragments[offset].isFixedParagraphSpacing,
           word.fragments.last?.isFixedParagraphSpacing != true {
            return (word.fragments[offset], word.fragments.last)
        }
        // Use the unpacked lists. Padding added for a box of specified
        // width is not an extra kern. A zero-width glue node (e.g. hfil)
        // still stops the search, unlike an explicit zero kern.
        var stack: [(ParagraphWord, Int)] = [(word, offset)]
        var first: Fragment?, last: Fragment?
        var found = false
        while let (list, start) = stack.popLast() {
            var i = start
            while i < list.fragments.count {
                try JobDeadline.check()
                let f = list.fragments[i]
                var character: Fragment?
                if let span = list.packedSpans[i] {
                    // A vertical box ends the margin search. Its children
                    // have already been packed with their own paragraph settings.
                    if span.isOpaqueVerticalBox(remaining: list.fragments.count - i) {
                        i += span.count
                        found = true
                        last = nil
                        continue
                    }
                    guard let raw = span.horizontalContents(remaining: list.fragments.count - i) else {
                        throw unsupportedMaterial
                    }
                    i += span.count
                    if !raw.fragments.isEmpty {
                        if i < list.fragments.count { stack.append((list, i)) }
                        stack.append((raw, 0))
                        break
                    }
                    if span.height == 0, span.depth == 0, f.width == 0 { continue }
                } else {
                    i += 1
                    guard f.encodedGlyph == nil, f.japanese == nil, f.leader == nil,
                          f.formula == nil || f.isRule || f.singleMathSymbolFont != nil || f.packedMathEdge != nil else { throw unsupportedMaterial }
                    if !f.text.isEmpty || f.packedMathEdge == .scriptGlyph || f.singleMathSymbolFont != nil {
                        character = f
                    } else if f.formula == nil, !f.isRule, f.flexGlue == nil, f.width == 0 {
                        if case .pgf = f.mark { throw unsupportedMaterial }
                        continue
                    }
                }
                if !found { first = character; found = true }
                last = character
            }
        }
        return (first, last)
    }
}
