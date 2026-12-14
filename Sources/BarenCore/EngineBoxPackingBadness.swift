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

    // A box operand can enter another formula or just copy a
    // register. Only a real completed pack may enable an observation
    // here. Drain older events before deciding what this operand did.
    func observeMathBox<T>(_ pack: () throws -> T) throws -> T {
        try advanceLayoutProbe()
        let before = boxPackingRevision
        inMathMode = false
        defer { inMathMode = true }
        let result = try pack()
        try advanceLayoutProbe()
        if boxPackingRevision != before { mathPackingRevision = boxPackingRevision }
        return result
    }

    // Array cells and rows are represented as math fragments and are
    // packed later. Never let an earlier box stand in for that pack.
    func invalidateMathAlignmentPacking() {
        mathPackingRevision = nil
        lastBoxPacking = .unavailable("math alignment packing")
    }

    func observedBoxPackingBadness() throws -> Int {
        try advanceLayoutProbe()
        if inMathMode, mathPackingRevision != boxPackingRevision {
            throw fail("Box packing badness inside math is unsupported")
        }
        switch lastBoxPacking {
        case .known(let value): return Int(value)
        case .unavailable(let context):
            throw fail("Box packing badness after " + context + " is unsupported")
        }
    }
}
