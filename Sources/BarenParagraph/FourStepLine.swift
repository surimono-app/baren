/// Physical positions for an already selected line of ordinary words under
/// symmetric 40/40/10 auto-expansion. This is not a document transform or a
/// font resolver: the caller supplies measured net capacity including font
/// kern effects, and retains the shaped source for each word and glyph.
package struct FourStepLine: Sendable {
    package struct Glyph: Sendable {
        package enum Weight: Int64, Sendable {
            case full = 1000, half = 500

            /// The full-rate change is rounded before applying the slot's
            /// weight. Input is the bounded magnitude of a width or kern.
            func capacity(for magnitude: Int64) -> Int64 {
                let gain = (magnitude * 40 + 500) / 1000
                return (gain * rawValue + 500) / 1000
            }
        }
        package let advanceSP: Int64
        package let weight: Weight
        package let kernAfterSP: Int64

        package init(advanceSP: Int64, weight: Weight, kernAfterSP: Int64 = 0) {
            self.advanceSP = advanceSP
            self.weight = weight
            self.kernAfterSP = kernAfterSP
        }
    }

    /// The adapter must verify the per-word stretch and shrink capacities
    /// against the source font and kern provenance. Equal-looking words can
    /// have different net limits. Bounds here do not establish that provenance.
    package struct Word: Sendable {
        package let segment: LineSegment
        package let capacitySP: Int64
        fileprivate let glyphs: [Glyph]

        package init(_ glyphs: [Glyph], leading: TeXGlue = .init(),
                     stretchSP: Int64, shrinkSP: Int64) throws {
            guard !glyphs.isEmpty, glyphs.count <= 8192, glyphs.last?.kernAfterSP == 0,
                  leading.isTeXDimension, leading.stretch.order == 0, leading.shrink.order == 0,
                  leading.stretch.amountSP >= 0, leading.shrink.amountSP >= 0,
                  leading.shrink.amountSP <= leading.widthSP,
                  stretchSP > 0, stretchSP == shrinkSP
            else { throw ParagraphBreakError.inputOutsideProfile }

            var width: Int64 = 0
            var gross: Int64 = 0
            for g in glyphs {
                try CompilationDeadline.check()
                guard (1...FourStepLine.maxSP).contains(g.advanceSP), g.kernAfterSP <= 0,
                      g.kernAfterSP > -g.advanceSP else { throw ParagraphBreakError.inputOutsideProfile }
                width += g.advanceSP + g.kernAfterSP
                // Only zero and negative kerns are admitted, so net capacity
                // cannot exceed the sum of the weighted full-rate gains.
                gross += g.weight.capacity(for: g.advanceSP)
            }
            guard width <= FourStepLine.maxSP, stretchSP <= min(width, gross) else {
                throw ParagraphBreakError.inputOutsideProfile
            }
            self.glyphs = glyphs
            capacitySP = stretchSP
            segment = LineSegment(widthSP: width, leading: leading)
        }
    }

    package struct Placement: Sendable {
        package let xSP: Int64
        package let advanceSP: Int64
        /// Horizontal only: 970 means 0.97 times normal width, height unchanged.
        package let horizontalPermille: Int64
    }

    private static let maxSP: Int64 = 1_073_741_823
    package let words: [[Placement]]
    /// End of the last word, excluding any final infinite fill.
    package let endSP: Int64
    /// Signed adjustment left for glue after applying the physical rates.
    package let residualSP: Int64

    /// Finite inter-word glue only. A final line additionally receives
    /// canonical parfill; no left/right skip, protrusion or discretionary.
    package init(_ line: ArraySlice<Word>, measureSP: Int64, terminal: Bool) throws {
        guard !line.isEmpty, line.count <= 8192, (1...Self.maxSP).contains(measureSP)
        else { throw ParagraphBreakError.inputOutsideProfile }
        // At most 8192 dimensions and glyphs: all totals and products
        // remain in Int64 even before checking the final position bounds.
        var natural: Int64 = 0
        var capacity: Int64 = 0
        var elasticity = LineElasticity()
        var count = 0
        for (i, word) in line.enumerated() {
            try CompilationDeadline.check()
            count += word.glyphs.count
            guard count <= 8192 else { throw ParagraphBreakError.inputOutsideProfile }
            if i != 0 {
                natural += word.segment.leading.widthSP
                elasticity.add(word.segment.leading)
            }
            natural += word.segment.widthSP
            capacity += word.capacitySP
        }
        guard natural <= Self.maxSP else { throw ParagraphBreakError.inputOutsideProfile }
        if terminal { elasticity.add(LineBreakSettings().lastLineFill) }

        let shortfall = measureSP - natural
        let adjusting = shortfall != 0 && !(terminal && shortfall > 0)
        let ratio = adjusting ? min(1000, (abs(shortfall) * 1000 + capacity / 2) / capacity) : 0
        // For a nonzero demand rounding to ratio zero, the original can
        // reuse earlier glue state. There is no line-local answer.
        guard !adjusting || ratio != 0 else { throw ParagraphBreakError.inputOutsideProfile }

        // Round the per-mille request before quantizing to a physical step.
        // Kerns affect measured capacity but never change in this profile.
        func scale(_ g: Glyph) -> Int64 {
            let request = (ratio * 40 * g.weight.rawValue + 500_000) / 1_000_000
            return 1000 + (shortfall < 0 ? -10 : 10) * ((request + 5) / 10)
        }
        func advance(_ g: Glyph) -> Int64 { (g.advanceSP * scale(g) + 500) / 1000 }
        var residual = shortfall
        for word in line {
            try CompilationDeadline.check()
            for g in word.glyphs { residual -= advance(g) - g.advanceSP }
        }

        var adjustment = LineGlueAdjustment(shortfallSP: residual, elasticity: elasticity)
        var packed: [[Placement]] = []
        var x: Int64 = 0
        for (i, word) in line.enumerated() {
            try CompilationDeadline.check()
            if i != 0 { x += try adjustment.width(of: word.segment.leading) }
            var positions: [Placement] = []
            for g in word.glyphs {
                let width = advance(g)
                guard width + g.kernAfterSP > 0, x + width <= Self.maxSP
                else { throw ParagraphBreakError.inputOutsideProfile }
                positions.append(Placement(xSP: x, advanceSP: width, horizontalPermille: scale(g)))
                x += width + g.kernAfterSP
            }
            packed.append(positions)
        }
        words = packed
        residualSP = residual
        endSP = x
    }
}
