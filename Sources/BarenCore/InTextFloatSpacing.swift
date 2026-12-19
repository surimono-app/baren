// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-float-format.md for original sources, changes, and maintenance.
import BarenParagraph

/// The baseline offset belongs to the frozen page geometry. The original
/// topskip (including its stretch and shrink) belongs to the vertical list.
enum InTextFloatStart {
    case first(height: Int64, baselineOffset: Int64, topSkip: TeXGlue)
    case following(separation: TeXGlue, noBreak: Bool, penalty: Int64)

    /// Natural gap in page geometry, before glue is stretched or shrunk.
    var width: Int64 {
        switch self {
        case let .first(height, offset, _): return max(0, offset - height)
        case let .following(separation, _, _): return separation.widthSP
        }
    }

    /// Only the natural width is adjusted. PageFlex adds both elastic
    /// components even if the first box has reduced the width to zero.
    var glue: TeXGlue {
        switch self {
        case let .first(height, _, skip): return skip.adjustedForFirstBox(height: height)
        case let .following(separation, _, _): return separation
        }
    }

    func append(_ box: NativeFloatBox?, paintedHeight: Int64? = nil, to nodes: inout [NativeColumnNode]) {
        if case let .following(_, noBreak, penalty) = self {
            nodes.appendFloatPenalty(penalty, noBreak: noBreak)
        }
        nodes.append(.glue(glue))
        if let box { nodes.append(.inTextFloat(box)) }
        else if let paintedHeight { nodes.append(.paintedFloat(height: paintedHeight)) }
        else { nodes.append(.unsupported("Missing original in-text float material")) }
    }
}

/// Resolve this only if the column survived the break after the float.
/// Vertical calls cancel the paragraph skip, even when its width is zero.
/// Inline calls insert the separation alone.
struct InTextFloatEnd {
    let separation: TeXGlue
    let paragraph: (width: Int64, glue: TeXGlue?)?

    func append(to nodes: inout [NativeColumnNode]) {
        nodes.append(.glue(separation))
        if let paragraph {
            let skip = paragraph.glue ?? TeXGlue(widthSP: paragraph.width)
            nodes.append(.glue(skip.negated))
        }
    }

    func apply(to spacing: inout PendingVerticalSpacing, depth: Int64) throws {
        try spacing.setFloatSeparation(separation, depth: depth, cancellingWidth: paragraph?.width ?? 0,
                                       cancellingGlue: paragraph?.glue)
        // The output routine runs the page builder before the caller sees
        // its registers. Only the preceding penalty is a legal cut here.
        spacing.contribute()
        spacing.canBreakAtGlue = false
    }
}

extension Array where Element == NativeColumnNode {
    // The held list was unboxed in a fresh output group. Its prevdepth
    // is ignored, so addpenalty cancels just the last nonzero skip.
    mutating func appendFloatPenalty(_ penalty: Int64, noBreak: Bool) {
        if !noBreak, case .glue(let skip, _)? = last, skip.widthSP != 0 {
            append(.glue(skip.negated))
            append(.penalty(penalty))
            append(.glue(skip))
        } else {
            append(.penalty(noBreak ? PageBreakCost.forbidden : penalty))
        }
    }
}
