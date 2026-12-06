// All three coefficients use TeX's signed 16.16 representation. For fil,
// fill and filll the integer represents a relative weight instead of points.
public struct TeXGluePart: Sendable, Equatable {
    public let amountSP: Int64
    public let order: Int
    public init(amountSP: Int64 = 0, order: Int = 0) {
        self.amountSP = amountSP
        self.order = order
    }
}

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
