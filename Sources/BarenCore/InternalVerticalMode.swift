// A vbox retains its original list, independently of later wd/ht/dp edits.
struct InternalVerticalMode {
    let group: Int
    var previousParagraphLines = 0
    var paragraph = false
    var lastSkip = TeXGlue()
    var previousDepth: Int64 = InterlineGap.ignoredDepth
    var packingNodes = false
    // Scoped to the interpreter frame, not the TeX group saved by the
    // loader. A finished child box must not mark its parent or siblings.
    var usedPackedTimesLoader = false
    // The TeX save stack can clear the pending field while leaving an
    // observed result (such as a global definition) in this evaluation.
    var earlierEagerFontRequest: SourcePoint?
    var nodes: [PackedVerticalNode] = []

    // Snapshot the tail before expansion. A request made while scanning
    // the next operand must still see the previously contributed node.
    mutating func refreshLastSkip() {
        if case .glue(let last, _) = nodes.last { lastSkip = last }
        else { lastSkip = TeXGlue() }
    }

    /// Append one newly built item. Unboxed lists, saved discards and
    /// adjustments are spliced as-is, without running these transitions.
    mutating func contribute(_ node: PackedVerticalNode,
                             interline: (Int64, Int64) -> TeXGlue?) {
        switch node {
        case .box(let box):
            if let spacing = interline(previousDepth, box.height) {
                nodes.append(.glue(spacing))
            }
            previousDepth = box.depth
        case .rule:
            previousDepth = InterlineGap.ignoredDepth
        case .previousDepth(let depth):
            previousDepth = depth
            return
        default: break
        }
        nodes.append(node)
    }

    struct Space {
        let starred: Bool
        let glue: TeXGlue
        let point: SourcePoint
    }

    // In vertical mode \vspace* restores prevdepth after its rule.
    // Splicing a paragraph adjustment also preserves the line's depth.
    // Neither path needs a rule transition here. The final zero glue
    // remains observable through \unskip and the packed box depth.
    mutating func appendSpace(_ space: Space) {
        if space.starred {
            nodes.append(.rule(width: nil, height: 0, depth: 0, point: space.point))
            nodes.append(.penalty(10_000))
        }
        nodes.append(.glue(space.glue))
        nodes.append(.glue(TeXGlue()))
    }

    enum Tail { case penalty, kern, glue }

    mutating func removeLast(_ kind: Tail) {
        switch (kind, nodes.last) {
        case (.penalty, .penalty?), (.kern, .kern?), (.glue, .glue?):
            nodes.removeLast()
        default: break
        }
    }
}

enum PackedVerticalNode: Sendable {
    case box(StoredHorizontalBox)
    case rule(width: Int64?, height: Int64, depth: Int64, point: SourcePoint)
    case glue(TeXGlue, leader: VerticalLeader? = nil)
    case kern(Int64)
    case penalty(Int64)
    case previousDepth(Int64)
    case mark(TeXPageMark, SourcePoint)
    case deferredIO(Int, savesPosition: Bool, SourcePoint)
    case color(DVIColorSpecial, SourcePoint)
    case positionedSpecial(PositionedDVISpecial, SourcePoint)
    case destination(String, SourcePoint, sourcePDFBox: Bool = false)
    case pageSpecial(VerticalPageSpecial)
    case pgfDeclaration(PGFSpecial)
}
