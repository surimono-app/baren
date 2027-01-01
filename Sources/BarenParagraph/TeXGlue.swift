// All three coefficients use TeX's signed 16.16 representation. For fil,
// fill and filll the integer represents a relative weight instead of points.
/// - Experimental: This declaration can change in a minor release.
public struct TeXGluePart: Sendable, Equatable {
    public let amountSP: Int64
    public let order: Int
    public init(amountSP: Int64 = 0, order: Int = 0) {
        self.amountSP = amountSP
        self.order = order
    }
}

/// - Experimental: This declaration can change in a minor release.
public struct TeXGlue: Sendable, Equatable {
    public let widthSP: Int64
    public let stretch: TeXGluePart
    public let shrink: TeXGluePart
    public init(widthSP: Int64 = 0, stretch: TeXGluePart = .init(), shrink: TeXGluePart = .init()) {
        self.widthSP = widthSP
        self.stretch = stretch
        self.shrink = shrink
    }
}


extension TeXGlue {
    var isTeXDimension: Bool {
        let range: ClosedRange<Int64> = -1_073_741_823...1_073_741_823
        return range.contains(widthSP) && range.contains(stretch.amountSP) && range.contains(shrink.amountSP)
            && (0...3).contains(stretch.order) && (0...3).contains(shrink.order)
    }
}

/// TeX stores the ratio when the box is packed. Apply it to the
/// cumulative glue at each output position, in that order. Dividing
/// the prefix by the available glue first can change a half-sp tie.
package struct GlueRatio: Sendable {
    private let factor: Double

    package init(shortfallSP: Int64, availableSP: Int64, limitShrink: Bool) {
        guard availableSP != 0 else { factor = 0; return }
        let quotient = Double(shortfallSP) / Double(availableSP)
        // A negative normal shrink total can still contain positive
        // individual components. Exhaust the normal shrink in that case.
        if shortfallSP < 0 && limitShrink && (availableSP < 0 || quotient < -1) {
            factor = -1
        } else { factor = quotient }
    }

    package func roundedMovement(at accumulatedSP: Int64) -> Int64 {
        // TeX's vet_glue bounds the movement of this position, leaving
        // the unrounded cumulative glue intact for the next one.
        return roundChange(accumulatedSP, limit: 1.0e9)
    }

    func roundedSpanMovement(for amountSP: Int64) -> Int64 {
        // TeX's alignment pass rounds a single glue component to a
        // Web2C integer before adding it to the span. Opposing components
        // can each exceed the output-position limit and still cancel.
        return roundChange(amountSP, limit: Double(Int32.max))
    }

    private func roundChange(_ amountSP: Int64, limit: Double) -> Int64 {
        let value = max(-limit, min(limit, Double(amountSP) * factor))
        // Web2C adds the signed half before truncation. For example,
        // 49 * (1 / 98) is just below 0.5, but adding 0.5 yields 1.
        return Int64(value >= 0 ? value + 0.5 : value - 0.5)
    }
}
