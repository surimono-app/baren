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

    // A box assignment can enter another formula or just copy a
    // register. Only a real completed pack may enable an observation
    // here. Drain older events before deciding what the assignment did.
    func executeMathBoxAssignment(_ token: TeXToken) throws {
        try advanceLayoutProbe()
        let before = boxPackingRevision
        inMathMode = false
        defer { inMathMode = true }
        try executeNestedBoxAssignment(token)
        try advanceLayoutProbe()
        if boxPackingRevision != before { mathPackingRevision = boxPackingRevision }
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
