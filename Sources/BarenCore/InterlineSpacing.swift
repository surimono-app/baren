// Dimensions at the point a line joins the vertical list. A font change
// can set a new leading while the saved glue still supplies its elasticity.
struct InterlineSpacing {
    var leading = 13 * scaledPointsPerPoint
    var lineSkip = scaledPointsPerPoint
    var limit: Int64 = 0

    func gap(previousDepth: Int64, height: Int64) -> InterlineGap {
        InterlineGap(baseline: leading, previousDepth: previousDepth, height: height, limit: limit)
    }

    // An explicit prevdepth controls the glue, not the actual bottom of
    // the preceding box. With no override this is also the display path.
    func distance(previousDepth: Int64, height: Int64, override: Int64? = nil) -> Int64 {
        let combined = previousDepth + height
        if let override, override <= InterlineGap.ignoredDepth { return combined }
        switch gap(previousDepth: override ?? previousDepth, height: height) {
        case .baseline(let width): return combined + width
        case .lineSkip: return combined + lineSkip
        }
    }

    func nativeGlue(previousDepth: Int64, height: Int64, registers: [String: TeXGlue]) -> TeXGlue? {
        guard previousDepth > InterlineGap.ignoredDepth else { return nil }
        return gap(previousDepth: previousDepth, height: height)
            .glue(baseline: registers["baselineskip"] ?? TeXGlue(widthSP: leading),
                  lineSkip: registers["lineskip"] ?? TeXGlue(widthSP: lineSkip))
    }

    // After a here-float both dimensions are zero. The output routine
    // contributes the selected register itself, including its saved width.
    func afterHereFloat(registers: [String: TeXGlue]) -> TeXGlue {
        switch gap(previousDepth: 0, height: 0) {
        case .baseline: return registers["baselineskip"] ?? TeXGlue(widthSP: leading)
        case .lineSkip: return registers["lineskip"] ?? TeXGlue(widthSP: lineSkip)
        }
    }
}
