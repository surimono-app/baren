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
