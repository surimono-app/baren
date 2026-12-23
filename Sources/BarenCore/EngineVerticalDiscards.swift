extension EngineJob {
    func savePageDiscard(_ node: PackedVerticalNode) throws {
        guard state.savingVDiscards > 0 else { return }
        guard pageDiscardList.count < 65_536 else { throw fail("Saved page discard limit exceeded") }
        pageDiscardList.append(node)
    }

    func takeSavedVerticalDiscards(page: Bool) throws -> [PackedVerticalNode] {
        if page {
            // The standard page layout currently keeps aggregate spacing,
            // not every discarded node. Reject that route instead of returning
            // a fabricated empty list. Explicit output retains the real nodes.
            // A strip supplies the measured spacing for its own action.
            guard !pageDiscardList.isEmpty || explicitOutput.activeDimensions != nil || explicitOutput.tracksListTail else {
                throw fail("Page discards outside a supported explicit output list are unsupported")
            }
            let result = pageDiscardList
            pageDiscardList.removeAll(keepingCapacity: true)
            return result
        }
        let result = splitDiscardList
        splitDiscardList.removeAll(keepingCapacity: true)
        return result
    }

    func appendSavedVerticalDiscards(page: Bool, at point: SourcePoint) throws {
        guard !inRestrictedHorizontalBox, !inMathMode else {
            throw fail("Cannot insert vertical discards in restricted horizontal or math mode")
        }
        emit(.paragraph)
        try advanceLayoutProbe()
        let nodes = try takeSavedVerticalDiscards(page: page)
        if try captureExplicitOutput(nodes, at: point) { return }
        for node in nodes {
            switch node {
            case .glue(let value, let leader): emit(.verticalSkip(value, leader: leader))
            case .kern(let value): emit(.verticalKern(value))
            case .penalty(let value): emit(.penalty(value, point))
            default: throw fail("Invalid node in a saved vertical discard list")
            }
        }
    }
}
