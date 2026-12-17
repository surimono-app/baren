// The painted line and its native packet must describe the same order.
// Keep the existing indirect LayoutMark payloads: neither a footnote nor a
// float needs to be copied into a second, independently ordered list.
struct PaintedLineMigrations {
    struct Event {
        let mark: LayoutMark
        let marksBefore: Int
    }

    private(set) var events: [Event] = []
    private var lineStart: Int?
    private(set) var hasFloats = false

    mutating func beginLine() { lineStart = events.count }
    mutating func endLine() { lineStart = nil }

    mutating func append(_ mark: LayoutMark, marksBefore: Int) {
        switch mark {
        case .float: hasFloats = true
        case .footnote: break
        case .pageMark:
            // Vertical page marks are not part of the next horizontal line.
            guard lineStart != nil else { return }
        default: return
        }
        events.append(Event(mark: mark, marksBefore: marksBefore))
    }

    var nativeMarks: [LayoutMark] {
        guard let lineStart, lineStart < events.count else { return [] }
        return events[lineStart...].map(\.mark)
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
