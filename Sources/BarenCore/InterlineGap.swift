// TeX's append_to_vlist compares the natural gap strictly with
// lineskiplimit. Only the width of baselineskip changes when it fits.
// Keep the choice separate from when each list reads its live registers.
enum InterlineGap: Equatable {
    case baseline(Int64)
    case lineSkip

    static let ignoredDepth = -1_000 * scaledPointsPerPoint

    init(baseline: Int64, previousDepth: Int64, height: Int64, limit: Int64) {
        let gap = baseline - previousDepth - height
        self = gap < limit ? .lineSkip : .baseline(gap)
    }

    var register: String {
        switch self {
        case .baseline: return "baselineskip"
        case .lineSkip: return "lineskip"
        }
    }

    func glue(baseline: @autoclosure () -> TeXGlue, lineSkip: @autoclosure () -> TeXGlue) -> TeXGlue {
        switch self {
        case .baseline(let width):
            let original = baseline()
            return TeXGlue(widthSP: width, stretch: original.stretch, shrink: original.shrink)
        case .lineSkip:
            return lineSkip()
        }
    }
}
