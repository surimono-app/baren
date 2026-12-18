/// The stock output routine adds an actual empty vbox, either to a
/// returned clearpage prefix or to close a column with too little room.
/// Keep its geometry and the nodes transferred to native output together.
struct EmptyColumnBox {
    let baseline: Int64
    private let flex: PageFlex
    private let glue: TeXGlue?
    private let returned: Bool

    init(returning prefix: ClearPagePrefix, from origin: Int64) {
        baseline = origin + prefix.topSkip.widthSP
        flex = prefix.flex
        glue = prefix.topSkip
        returned = true
    }

    init(firstBaseline: Int64, topSkip: TeXGlue) throws {
        let skip = topSkip.adjustedForFirstBox(height: 0)
        var flex = PageFlex()
        try flex.add(skip)
        self.flex = flex
        baseline = firstBaseline
        glue = skip
        returned = false
    }

    init(after last: PageBox, spacing: PendingVerticalSpacing, extraGap: TeXGlue?) throws {
        var pending = spacing
        if let extraGap { try pending.appendGluePreservingDepth(extraGap) }
        baseline = last.baseline + last.depth + pending.width
        flex = last.cumulativeFlex + pending.flex
        // The pending spacing is already in the native list.
        glue = extraGap
        returned = false
    }

    // The cut must precede even the first glue we contribute to the list.
    func record(startingAt cut: PageCut, native: Bool, nodes: inout [NativeColumnNode]) -> PageBox {
        if native { appendNodes(to: &nodes) }
        return PageBox(start: cut, baseline: baseline, height: 0, depth: 0,
                       cumulativeFlex: flex, widthContribution: 0)
    }

    private func appendNodes(to nodes: inout [NativeColumnNode]) {
        if let glue { nodes.append(.glue(glue)) }
        nodes.append(.emptyVBox)
        // The returned clearpage prefix prevents a break here. For
        // a crowded column the caller supplies the forced break itself.
        if returned { nodes.append(.penalty(PageBreakCost.forbidden)) }
    }
}
