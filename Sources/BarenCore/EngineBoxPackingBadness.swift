import BarenParagraph

// TeX's last_badness is a job observation, not a scoped register. Rendering
// measurements must never create a new observation of an already packed box.
enum BoxPackingObservation {
    case known(Int64)
    case unavailable(String)
}

extension EngineJob {
    // State-only output actions do not replay their events through Layout.
    // A lowered real natural pack still changes TeX's global observation.
    func consumeNonpaintingBoxPack(_ event: EngineEvent) -> Bool {
        guard case .completedNaturalBoxPack = event else { return false }
        lastBoxPacking = .known(0)
        return true
    }

    func attachBoxPackingObserver() {
        pageProbe?.observeBoxPacking = { [weak self] observation in
            self?.lastBoxPacking = observation
        }
    }

    func observedBoxPackingBadness() throws -> Int {
        guard !inMathMode else { throw fail("Box packing badness inside math is unsupported") }
        try advanceLayoutProbe()
        switch lastBoxPacking {
        case .known(let value): return Int(value)
        case .unavailable(let context):
            throw fail("Box packing badness after " + context + " is unsupported")
        }
    }
}

extension EngineJob {
    // The first-page backend special wraps a vertical box in a new vbox to
    // its original height+depth. The wrapper unpacks its raw children and
    // appends a zero kern, so any glue setting of the old box is recomputed.
    func observeFirstPageBoxRepacking(_ box: StoredHorizontalBox) throws {
        guard let list = box.verticalList else {
            lastBoxPacking = .unavailable("first-page horizontal shipout wrapping")
            return
        }
        var natural: Int64 = 0
        var elasticity = LineElasticity()
        for node in list {
            switch node {
            case .box(let child): natural += child.height + child.depth
            case .rule(_, let height, let depth, _): natural += height + depth
            case .glue(let glue, _): natural += glue.widthSP; elasticity.add(glue)
            case .kern(let width): natural += width
            case .penalty, .mark, .previousDepth, .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration: break
            }
        }
        lastBoxPacking = .known(try elasticity.packingBadness(
            shortfallSP: box.height + box.depth - natural, hasNodes: true))
    }
}
