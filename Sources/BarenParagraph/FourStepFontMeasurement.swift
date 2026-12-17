extension FourStepLine.Word {
    package struct Slot: Sendable {
        package let code: UInt8
        package let weight: FourStepLine.Glyph.Weight
        /// nil permits the font's pair action. Explicit zero suppresses it.
        package let explicitKernAfterSP: Int64?

        package init(_ code: UInt8, weight: FourStepLine.Glyph.Weight, explicitKernAfterSP: Int64? = nil) {
            self.code = code
            self.weight = weight
            self.explicitKernAfterSP = explicitKernAfterSP
        }
    }

    /// Measure a word in an already verified 8-bit TFM with symmetric
    /// 40/40/10 autoexpand. Font selection, boundary programs and ligature
    /// shaping are outside this adapter. Only direct slots, ordinary
    /// inter-slot kerns and the already supported weights are admitted.
    package init(measuring slots: [Slot], in font: TeXFontMetrics, sizeSP: Int64,
                 leading: TeXGlue = .init()) throws {
        guard !slots.isEmpty, slots.count <= 8192, slots.last?.explicitKernAfterSP == nil,
              (1..<(1 << 27)).contains(sizeSP), font.rightBoundaryCharacter == nil,
              !font.hasLeftBoundaryProgram
        else { throw ParagraphBreakError.inputOutsideProfile }

        var weights: [UInt8: FourStepLine.Glyph.Weight] = [:]
        var glyphs: [FourStepLine.Glyph] = []
        var net: Int64 = 0
        for (i, slot) in slots.enumerated() {
            try CompilationDeadline.check()
            // One verified font instance has one efcode for each slot.
            guard weights[slot.code] == nil || weights[slot.code] == slot.weight,
                  let width = font.width(of: slot.code, at: sizeSP),
                  (1...1_073_741_823).contains(width)
            else { throw ParagraphBreakError.inputOutsideProfile }
            weights[slot.code] = slot.weight
            net += slot.weight.capacity(for: width)

            var kern: Int64 = 0
            if let explicit = slot.explicitKernAfterSP {
                // An explicit kern interrupts the pair program. It changes
                // natural width and placement, but not expansion capacity.
                kern = explicit
            } else if i + 1 < slots.count,
                      let action = font.pairAction(after: slot.code, before: slots[i + 1].code) {
                guard case let .kern(fix) = action,
                      let scaled = TeXFontMetrics.scaleFixWord(fix, sizeSP: sizeSP),
                      scaled <= 0, scaled > -width
                else { throw ParagraphBreakError.inputOutsideProfile }
                kern = scaled
                // A font kern is charged at the LEFT slot's weight. The
                // kern itself remains unchanged in the physical line.
                net -= slot.weight.capacity(for: -scaled)
            }
            glyphs.append(.init(advanceSP: width, weight: slot.weight, kernAfterSP: kern))
        }
        // At 40 per mille the first rounding has denominator 25, so
        // integral advances cannot hit a half-sp tie. Capacities in the
        // two directions are equal; invalid words still use the shared gate.
        try self.init(glyphs, leading: leading, stretchSP: net, shrinkSP: net)
    }
}
