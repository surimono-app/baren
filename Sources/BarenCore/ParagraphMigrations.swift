// Keep the indirect LayoutMark payloads in source order. A native line
// records every migration, even when its node reaches the column later.
struct PaintedLineMigrations {
    struct Event {
        let mark: LayoutMark
        let marksBefore: Int
    }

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
        case .footnote(let note): return note.origin != .afterFloat
        default: return false
        }
    }
}

// Outer adjustments migrate once, after their containing line enters the
// page builder. Marks share their order: a mark after a forced adjustment
// belongs to the next page. Floating material has a different admission path.
struct OuterParagraphAdjustments {
    enum Migration {
        case adjustment(Int, SourcePoint)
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

    mutating func beginParagraph(_ words: [ParagraphWord], packing: Bool, hasInsertions: Bool) throws {
        // Most paragraphs have no adjustment list. Avoid scanning their
        // fragments again after making the final line selection.
        let needed = !packing && !material.isEmpty && words.contains { word in
            word.fragments.contains { fragment in
                fragment.verticalAdjustment.map { material[$0] != nil } ?? false
            }
        }
        guard needed else { extracting = false; return }
        guard !hasInsertions, !words.contains(where: { word in
            word.fragments.contains { fragment in
                switch fragment.mark { case .footnote?, .float?: return true; default: return false }
            }
        }) else {
            throw BarenError("Outer paragraph vertical adjustments with floating material or insertions are unsupported")
        }
        extracting = true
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
