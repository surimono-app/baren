/// Single verified 8-bit TFM and size, unrotated baseline and one paint
/// style. This plan is not Page IR and must not be exported as plain DVI.
package struct FourStepPaint: Sendable {
    package struct Glyph: Sendable {
        package let wordIndex, slotIndex: Int
        package let code: UInt8
        /// Physical origin and advance, already adjusted in TeX sp.
        package let xSP, advanceSP: Int64
        /// Paint the unscaled outline here, at local y = 0. Do not
        /// multiply the physical origin or advance by the matrix again.
        package let localXSP: Double
    }

    package struct Span: Sendable {
        package let horizontalPermille: Int64
        package let glyphs: [Glyph]
        /// Font size is unchanged. Only local x is scaled, then the
        /// baseline origin is translated in sp. No PGF-style rotation.
        package let matrix: (a: Double, b: Double, c: Double, d: Double, e: Double, f: Double)
    }

    package let sizeSP, endSP: Int64
    package let spans: [Span]

    /// The caller retains the verified font and the shaped source. The
    /// first word's leading glue is discarded at the selected line break.
    /// endSP is absolute and excludes any unpainted terminal fill.
    package init(_ words: [(slots: [FourStepLine.Word.Slot], leading: TeXGlue)],
                 in font: TeXFontMetrics, sizeSP: Int64, originSP: Int64, baselineSP: Int64,
                 measureSP: Int64, terminal: Bool) throws {
        let range: ClosedRange<Int64> = -1_073_741_823...1_073_741_823
        guard range.contains(originSP), range.contains(baselineSP),
              !words.isEmpty, words.count <= 8192
        else { throw ParagraphBreakError.inputOutsideProfile }

        var count = 0
        var weights: [UInt8: FourStepLine.Glyph.Weight] = [:]
        var measured: [FourStepLine.Word] = []
        for word in words {
            guard word.slots.count <= 8192 - count else { throw ParagraphBreakError.inputOutsideProfile }
            count += word.slots.count
            for slot in word.slots {
                try CompilationDeadline.check()
                if let old = weights.updateValue(slot.weight, forKey: slot.code), old != slot.weight {
                    throw ParagraphBreakError.inputOutsideProfile
                }
            }
            measured.append(try .init(measuring: word.slots, in: font, sizeSP: sizeSP, leading: word.leading))
        }

        let line = try FourStepLine(measured[...], measureSP: measureSP, terminal: terminal)
        guard range.contains(originSP + line.endSP) else { throw ParagraphBreakError.inputOutsideProfile }

        var result: [Span] = []
        var pending: [Glyph] = []
        var rate: Int64 = 0
        var anchor: Int64 = 0
        func flush() {
            guard !pending.isEmpty else { return }
            result.append(Span(horizontalPermille: rate, glyphs: pending,
                               matrix: (Double(rate) / 1000, 0, 0, 1, Double(anchor), Double(baselineSP))))
            pending = []
        }
        for (i, word) in line.words.enumerated() {
            for (j, mark) in word.enumerated() {
                try CompilationDeadline.check()
                let x = originSP + mark.xSP
                // A negative kern can put an earlier glyph's right
                // edge beyond the last advance in the line.
                guard range.contains(x), range.contains(x + mark.advanceSP) else {
                    throw ParagraphBreakError.inputOutsideProfile
                }
                if mark.horizontalPermille != rate {
                    flush()
                    rate = mark.horizontalPermille
                    anchor = x
                }
                // Invert the span's x scale once from each absolute
                // position. Kerns and inter-word glue are never scaled.
                let localX = Double((x - anchor) * 1000) / Double(rate)
                pending.append(Glyph(wordIndex: i, slotIndex: j, code: words[i].slots[j].code,
                                     xSP: x, advanceSP: mark.advanceSP, localXSP: localX))
            }
        }
        flush()
        spans = result
        self.sizeSP = sizeSP
        endSP = originSP + line.endSP
    }
}
