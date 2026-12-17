import BarenParagraph

/// Contributions waiting for a real page-builder trigger in a custom
/// output routine. A consumed prefix is invisible to tail operations,
/// including those performed recursively while a box ships.
struct NativeSourceContributions {
    static let limit = 65_536
    private var events: [EngineEvent] = []
    private var cursor = 0
    private(set) var hasSplice = false
    private(set) var isDraining = false
    var hasPending: Bool { cursor < events.count }
    var tail: EngineEvent? { hasPending ? events.last : nil }

    var spliceContext: NativeSpliceContext? {
        guard hasSplice else { return hasPending ? nil : .initial }
        if case .appendStoredBox? = tail { return .afterBox }
        return .continuation
    }

    private func requireSpace(for count: Int) throws {
        guard count <= Self.limit - (events.count - cursor) else {
            throw BarenError("Native source contribution limit exceeded")
        }
    }

    mutating func append(_ event: EngineEvent) throws {
        try requireSpace(for: 1)
        events.append(event)
    }

    mutating func appendSplice(_ slice: ArraySlice<EngineEvent>) throws {
        // Validate the complete list before exposing its first contribution.
        for (index, event) in slice.enumerated() {
            switch event {
            case .appendStoredBox, .primitiveMark, .penalty, .addVerticalGlue, .verticalKern,
                 .verticalLeaders, .deferredIO,
                 .beginBoxMeasurement, .inlineRule, .storeMeasuredBox:
                try requireSpace(for: index + 1)
            default: throw BarenError("Unsupported native source splice event")
            }
        }
        events.append(contentsOf: slice)
        if !slice.isEmpty { hasSplice = true }
    }

    enum Action {
        case proceed
        case consumed
        case drainBeforeFloat
    }

    mutating func before(_ event: EngineEvent) throws -> Action {
        guard hasPending, !isDraining else { return .proceed }
        switch event {
        case .verticalKern, .primitiveMark, .runningMark, .formattedRunningMark,
             .emptySpecial, .hyperrefSpecial, .colorSpecial, .pgfSpecial, .dviPaperSpecial, .documentViewSpecial,
             .deferredIO, .inlineAnchor, .anchor:
            try append(event)
        case .horizontalKern(let amount, _):
            try append(.verticalKern(amount))
        case .removeLastGlue:
            if tail?.verticalSkipGlue != nil { removeTail() }
        case .removeLastPenalty:
            if case .penalty? = tail { removeTail() }
        case .removeLastKern:
            // Only the unprocessed contribution list is mutable here.
            // A different final node makes TeX's \unkern a no-op.
            if case .verticalKern? = tail { removeTail() }
        case .beginFloat where events[cursor...].allSatisfy({ $0.verticalSkipGlue != nil }):
            return .drainBeforeFloat
        case .nonDiscardableSpace, .directShipout, .beginCenter, .endCenter,
             .beginSection, .endSection, .heading, .header,
             .displayMath, .spacedDisplayMath, .configuredDisplayMath, .beginDisplayMath,
             .beginDisplayAlignment, .startDisplayAlignmentRows, .endDisplayAlignment,
             .beginColumnHeading, .endColumnHeading, .columnFootnote, .leadingFootnote,
             .beginFloat, .endFloatBody, .endFloatInner, .packFloatBox, .handoffFloat, .endFloat:
            throw BarenError("This vertical operation with pending native source contributions is unsupported")
        default: return .proceed
        }
        return .consumed
    }

    mutating func coalesce(_ glue: TeXGlue) throws {
        guard let last = tail?.verticalSkipGlue, last.widthSP != 0 else {
            try append(.addVerticalGlue(glue))
            return
        }
        var replacement = glue
        if glue.widthSP <= last.widthSP {
            guard glue.widthSP < 0, last.widthSP > 0 else { return }
            guard let combined = last.adding(glue) else { throw BarenError("Vertical glue arithmetic overflow") }
            replacement = combined
        }
        // The kernel's @xaddvskip appends cancellation and replacement
        // nodes. Keep the old node: unskip can expose either predecessor
        // before a real page-builder trigger processes this contribution.
        let cancellation = TeXGlue(widthSP: -last.widthSP,
            stretch: .init(amountSP: -last.stretch.amountSP, order: last.stretch.order),
            shrink: .init(amountSP: -last.shrink.amountSP, order: last.shrink.order))
        try requireSpace(for: 2)
        events.append(.addVerticalGlue(cancellation))
        events.append(.addVerticalGlue(replacement))
    }

    mutating func beginDrain() -> Bool {
        guard hasPending, !isDraining else { return false }
        isDraining = true
        return true
    }

    mutating func next() throws -> EngineEvent? {
        guard isDraining, hasPending else { return nil }
        try JobDeadline.check()
        // Advance before dispatch. A callback may inspect the remaining
        // source or append further material to this same list.
        defer { cursor += 1 }
        return events[cursor]
    }

    mutating func endDrain() {
        isDraining = false
        // Even on failure, never restore events already handed to layout.
        // Keep any unread suffix, but do not leave an empty splice active.
        resetIfExhausted()
    }

    private mutating func removeTail() {
        events.removeLast()
        resetIfExhausted()
    }

    private mutating func resetIfExhausted() {
        guard !hasPending else { return }
        hasSplice = false
        events.removeAll(keepingCapacity: true)
        cursor = 0
    }
}
