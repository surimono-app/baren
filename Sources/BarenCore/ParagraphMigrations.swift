// Keep the indirect LayoutMark payloads in source order. A native line
// records every migration, even when its node reaches the column later.
struct PaintedLineMigrations {
    struct Event {
        let mark: LayoutMark
        let marksBefore: Int
    }

    enum InsertionOrder { case ordinary, beforeAdjustment, afterAdjustment }
    enum FloatReturn { case noFloat, stock, registerless }

    struct Delivery {
        let events: [Event]
        let finalFloat: FloatReturn
        let markCount: Int

        // The count belongs to the original page. An earlier insertion
        // may have shipped that page by the time we admit this float.
        func laterMarks(than event: Event) -> Int { markCount - event.marksBefore }
    }

    private(set) var events: [Event] = []
    private var lineStart: Int?
    private var lastFloat: FloatReturn = .noFloat
    private enum Phase { case collecting, beforeFirstFloat, delivering }
    private var phase: Phase = .collecting
    var hasFloats: Bool { phase == .beforeFirstFloat || lastFloat != .noFloat }

    mutating func beginLine() { lineStart = events.count }
    mutating func endLine() { lineStart = nil }

    mutating func append(_ mark: LayoutMark, marksBefore: Int) {
        let captured: LayoutMark
        switch mark {
        case .float(let box):
            lastFloat = box.placement.register == nil ? .registerless : .stock
            captured = mark
        case .enlargement: captured = mark
        case .footnote(var note):
            // The final painted line determines the origin. The source
            // fragment does not yet know which floats share that line.
            note.origin = lastFloat == .noFloat ? .line : .afterFloat
            captured = .footnote(note)
        case .pageMark:
            // Vertical page marks are not part of the next horizontal line.
            guard lineStart != nil else { return }
            captured = mark
        default: return
        }
        events.append(Event(mark: captured, marksBefore: marksBefore))
    }

    var nativeMarks: [LayoutMark] {
        guard let lineStart, lineStart < events.count else { return [] }
        return events[lineStart...].map(\.mark)
    }

    // Detach before the page builder can run. The original line still
    // blocks an early column handoff until its first float is admitted.
    mutating func takeLine(markCount: Int) throws -> Delivery {
        guard phase == .collecting else { throw BarenError("Nested paragraph line migration is unsupported") }
        let line = Delivery(events: events, finalFloat: lastFloat, markCount: markCount)
        self = Self()
        phase = line.finalFloat == .noFloat ? .delivering : .beforeFirstFloat
        return line
    }

    mutating func beginFloatPlacement() { phase = .delivering }

    mutating func finishDelivery() throws {
        guard phase == .delivering, events.isEmpty else {
            throw BarenError("Undelivered paragraph material during line migration")
        }
        phase = .collecting
    }

    // Float placement supplies its own box. A subsequent note contributes
    // its native mark only at admission, possibly in another column.
    static func travelsWithNativeLine(_ mark: LayoutMark) -> Bool {
        switch mark {
        case .pageMark: return true
        case .footnote(let note): return note.origin != .afterFloat && note.origin != .afterAdjustment
        default: return false
        }
    }
}

// Outer adjustments migrate once, after their containing line enters the
// page builder. Marks share their order: a mark after a forced adjustment
// belongs to the next page. Line events retain their own admission logic.
struct OuterParagraphAdjustments {
    enum Scope {
        case full, spacingOnly, numberedSpacing, unavailable

        func accepts(_ nodes: [OuterAdjustmentNode]) -> Bool {
            switch self {
            case .full: return true
            case .unavailable: return false
            case .numberedSpacing:
                if nodes.count == 1 {
                    switch nodes[0] {
                    case .penalty(let value) where LineNumberOutput.adjustment(value) || value >= -10_000:
                        return true
                    case .kern: return true
                    default: break
                    }
                }
                fallthrough
            case .spacingOnly:
                // A starred skip has a zero-height rule and a nonbreaking
                // penalty, followed by the requested glue and a zero skip.
                if nodes.count == 4, case .zeroHeightRule = nodes[0],
                   case .penalty(PageBreakCost.forbidden) = nodes[1],
                   case .glue = nodes[2], case .glue(let end) = nodes[3], end == TeXGlue() {
                    return true
                }
                return !nodes.isEmpty && nodes.allSatisfy {
                    if case .glue = $0 { return true }
                    return false
                }
            }
        }
    }

    enum Migration {
        case adjustment(Int, SourcePoint)
        case lineEvent
        case mark(ColumnMark, SourcePoint)
    }

    private var material: [Int: [OuterAdjustmentNode]] = [:]
    private var extracting = false
    private var pending: [Migration] = []

    mutating func register(_ id: Int, _ nodes: [OuterAdjustmentNode], at point: SourcePoint) throws {
        guard material[id] == nil else {
            throw EngineDiagnostic(point: point, reason: "Duplicate outer paragraph vertical adjustment")
        }
        material[id] = nodes
    }

    mutating func beginParagraph(_ words: [ParagraphWord], packing: Bool, scope: Scope) throws {
        extracting = false
        guard !packing, !material.isEmpty else { return }
        // A later token can add a float or insertion after registration.
        // Only line spacing can interleave with those migrations. Inspect
        // the actual paragraph, not markers registered for another list.
        var needed = false
        var hasInsertions = false
        var onlySpacing = true
        for word in words {
            for fragment in word.fragments {
                if let id = fragment.verticalAdjustment, let nodes = material[id] {
                    needed = true
                    let shared: Scope = scope == .numberedSpacing ? .numberedSpacing : .spacingOnly
                    if !shared.accepts(nodes) { onlySpacing = false }
                }
                switch fragment.mark {
                case .enlargement?, .footnote?, .float?: hasInsertions = true
                default: break
                }
            }
        }
        guard needed else { return }
        guard scope != .unavailable, onlySpacing || (scope == .full && !hasInsertions) else {
            throw BarenError("Outer paragraph vertical adjustments with floating material or insertions are unsupported")
        }
        extracting = true
    }

    var hasLineEvents: Bool {
        pending.contains { if case .lineEvent = $0 { return true }; return false }
    }

    mutating func captureLineEventIfNeeded() {
        if extracting { pending.append(.lineEvent) }
    }

    mutating func capture(_ id: Int, at point: SourcePoint) throws {
        guard extracting, material[id] != nil else {
            throw EngineDiagnostic(point: point, reason: "Unextracted vertical adjustment in packed material")
        }
        pending.append(.adjustment(id, point))
    }

    mutating func captureIfNeeded(_ mark: ColumnMark, at point: SourcePoint) -> Bool {
        guard extracting else { return false }
        pending.append(.mark(mark, point))
        return true
    }

    // Detach the line before a contribution can invoke an output routine.
    // Leave the actual nodes in the table until each marker is processed.
    mutating func takeLine() -> [Migration] {
        let line = pending
        pending.removeAll(keepingCapacity: true)
        return line
    }

    mutating func takeMaterial(_ id: Int, at point: SourcePoint) throws -> [OuterAdjustmentNode] {
        guard let nodes = material.removeValue(forKey: id) else {
            throw EngineDiagnostic(point: point, reason: "Missing outer paragraph vertical adjustment")
        }
        return nodes
    }

    mutating func endParagraph() {
        extracting = false
        pending.removeAll(keepingCapacity: true)
    }
}

// Adjustments and marks come from the paragraph. The painted line supplies
// a separate stream of insertions. Pair the two lazily so a page break
// cannot move a later insertion ahead of its marker or consume it twice.
struct AdjustedLineMigrations {
    enum Step {
        case adjustment(Int, SourcePoint)
        case mark(ColumnMark, SourcePoint)
        case insertion(PaintedLineMigrations.Event, PaintedLineMigrations.InsertionOrder)
    }

    private var markers: Array<OuterParagraphAdjustments.Migration>.Iterator
    private var insertions: Array<PaintedLineMigrations.Event>.Iterator
    private var order = PaintedLineMigrations.InsertionOrder.beforeAdjustment

    init(markers: [OuterParagraphAdjustments.Migration], insertions: [PaintedLineMigrations.Event]) {
        self.markers = markers.makeIterator()
        self.insertions = insertions.makeIterator()
    }

    mutating func next() throws -> Step? {
        guard let marker = markers.next() else {
            guard insertions.next() == nil else { throw BarenError("Extra insertion on adjusted line") }
            return nil
        }
        switch marker {
        case let .adjustment(id, point):
            order = .afterAdjustment
            return .adjustment(id, point)
        case let .mark(mark, point):
            return .mark(mark, point)
        case .lineEvent:
            guard let event = insertions.next() else { throw BarenError("Missing insertion on adjusted line") }
            return .insertion(event, order)
        }
    }
}
