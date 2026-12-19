/// How much of a single insertion the current page builder has charged.
/// A break at the end keeps the entire box and changes only the penalty.
/// A prefix is provisional. The original list stays intact until shipout.
enum FootnoteReservation: Sendable {
    case whole
    // A full note with a known caller. A sibling can still split this class.
    case measured(afterBox: Int)
    case end(afterBox: Int)
    case prefix(afterBox: Int, cut: VerticalBreak)
    // Further insertions in a split class change the cost, not the goal.
    case waiting(afterBox: Int, penalty: Int64)

    var isWaiting: Bool {
        if case .waiting = self { return true }
        return false
    }

    var splitAfterBox: Int? {
        switch self {
        case .whole, .measured: return nil
        case .end(let position), .prefix(let position, _), .waiting(let position, _): return position
        }
    }

    var callerBox: Int? {
        if case .measured(let position) = self { return position }
        return splitAfterBox
    }

    var prefix: VerticalBreak? {
        if case .prefix(_, let cut) = self { return cut }
        return nil
    }

    var penalty: Int64 {
        switch self {
        case .whole, .measured: return 0
        case .end: return -PageBreakCost.forbidden
        case .prefix(_, let cut): return cut.penalty
        case .waiting(_, let penalty): return penalty
        }
    }
}

/// Once an insertion class splits, later notes add their floating
/// penalties in encounter order without reducing the column goal.
struct SplitFootnoteClass {
    private let register: Int
    private var penalty: Int64

    init?(_ note: ColumnFootnote, reservation: FootnoteReservation) {
        guard let material = note.material, reservation.splitAfterBox != nil, reservation.prefix == nil else { return nil }
        register = material.register
        penalty = reservation.penalty
    }

    mutating func hold(_ note: ColumnFootnote, afterBox position: Int) throws -> FootnoteReservation {
        guard note.material?.register == register else { throw note.unsupportedSplit }
        penalty += note.floatCost
        return .waiting(afterBox: position, penalty: penalty)
    }
}

/// A snapshot for one insertion attempt. Choosing a reservation never
/// appends a note, changes the page goal or runs the output routine.
struct FootnoteAdmission {
    enum Decision {
        case reserve(FootnoteReservation, skip: Int64)
        case retry(after: PageBreakPoint)
    }

    let bodyHeight: Int64
    let available: Int64
    let used: Int64
    let shrink: Int64
    let classHeightBefore: Int64?
    let boxCount: Int
    let beforePage: Bool
    let unheldStock: Bool
    let singleColumn: Bool

    func decide(_ note: ColumnFootnote, admitted notes: [ColumnFootnote],
                history: PageBreakHistory) throws -> Decision {
        let first = classHeightBefore == nil
        if first, note.skip.shrink.order != 0, note.skip.shrink.amountSP != 0 {
            throw EngineDiagnostic(point: note.source, reason: "Infinite shrink in insertion glue")
        }
        let height = note.height + note.depth
        if let prior = notes.last, let split = prior.splitAfterBox {
            // Keep the original list in chronological order. Defer the
            // fit test until the receiving column reads the insertion.
            // A box can arrive without a legal break (e.g. nointerlineskip).
            // Keep this caller's actual index for replay, even in that case.
            guard unheldStock, singleColumn, !beforePage, split <= boxCount, height <= note.limit,
                  prior.earlierBreak(afterBox: split, in: history, for: .insertion) != nil,
                  var insertion = SplitFootnoteClass(prior, reservation: prior.reservation) else {
                throw note.unsupportedSplit
            }
            return .reserve(try insertion.hold(note, afterBox: boxCount), skip: 0)
        }
        guard (classHeightBefore ?? 0) + height <= note.limit else { throw note.unsupportedSplit }
        let skip = first ? note.skip.widthSP : 0
        // TeX accepts a nonpositive insertion even on an overfull page.
        if height <= 0 || height + skip <= available - used + shrink {
            if !beforePage, boxCount > 0, unheldStock, singleColumn, note.insertion != nil {
                return .reserve(.measured(afterBox: boxCount), skip: skip)
            }
            return .reserve(.whole, skip: skip)
        }

        // A single intact box has no cut before its end. The next legal break
        // competes with earlier ones and a following skip can add shrink.
        if boxCount > 0, unheldStock, singleColumn, note.canReserveEnd,
           canWait(for: note, admitted: notes, history: history) {
            return .reserve(.end(afterBox: boxCount), skip: skip)
        }

        // If an earlier break wins, its caller takes the intact note with
        // it. A selected prefix must never be published as a complete note.
        if !beforePage, note.migratedFromLine, !note.singleBox, height <= bodyHeight, unheldStock,
           notes.allSatisfy({ $0.insertion?.register == note.insertion?.register }),
           history.finiteInteriorBreak(before: boxCount, footnotes: notes.count) != nil,
           let nodes = note.material?.box.verticalList {
            let cut = try VerticalBreak.select(nodes, target: available - used - skip, maxDepth: note.splitMaxDepth)
            return .reserve(.prefix(afterBox: boxCount, cut: cut), skip: skip)
        }
        guard note.singleBox, height <= bodyHeight, let earlier = history.interiorBreak(before: boxCount) else {
            throw note.unsupportedSplit
        }
        return .retry(after: earlier)
    }

    private func canWait(for note: ColumnFootnote, admitted notes: [ColumnFootnote],
                         history: PageBreakHistory) -> Bool {
        if notes.isEmpty {
            if note.migratedFromLine, used > available + shrink { return true }
        } else {
            // The first note may have fitted. Any later note, including
            // one contributed vertically, can be the one to split the class.
            guard let register = note.material?.register,
                  notes.allSatisfy({ $0.material?.register == register }) else { return false }
        }
        return note.height + note.depth <= bodyHeight
            && note.earlierBreak(afterBox: boxCount, in: history, for: .insertion) != nil
    }
}

extension ColumnFootnote {
    enum BreakUse { case insertion, floatPlacement }

    // A preceding float or line adjustment can leave a cut between
    // a line and its note. The same-box cut for an independent
    // vertical insertion is only supported during insertion admission.
    func earlierBreak(afterBox position: Int, in history: PageBreakHistory, for use: BreakUse) -> PageBreakPoint? {
        switch (origin, use) {
        case (.afterFloat, _), (.afterAdjustment, _), (.vertical, .insertion): return history.finiteBreak(through: position)
        case (.line, _), (.vertical, .floatPlacement): return history.finiteInteriorBreak(before: position)
        }
    }

    // Keep the intact list across carries. A prefix chosen provisionally
    // in the previous column need not be the split in this one.
    func carriedSplit(afterBox position: Int, room: Int64) throws -> FootnoteReservation {
        if canReserveEnd { return .end(afterBox: position) }
        guard let nodes = material?.box.verticalList else {
            // A premeasured end with no original list can only keep its end.
            guard case .end = reservation else { throw unsupportedSplit }
            return .end(afterBox: position)
        }
        let cut = try VerticalBreak.select(nodes, target: room, maxDepth: splitMaxDepth)
        return cut.cut == nodes.count ? .end(afterBox: position) : .prefix(afterBox: position, cut: cut)
    }

    var unsupportedSplit: EngineDiagnostic {
        EngineDiagnostic(point: source, reason: "Footnote insertion requires splitting or deferral to another column")
    }
}

/// A scored cut includes every insertion seen at that time. A held
/// insertion is removed from the outgoing line with the other marks,
/// but its material travels with the contributions to the next column.
struct FootnoteSelection {
    let point: PageBreakPoint
    let heldMarkIDs: [Int]
    let heldInsertionCount: Int64
    let carriedNotes: [ColumnFootnote]

    init(at selected: PageBreakPoint, notes: [ColumnFootnote], allowsWaiting: Bool) throws {
        var adjusted = selected
        let seen = selected.cut.footnotes
        guard (0...notes.count).contains(seen) else {
            throw BarenError("Invalid footnote count at a column break")
        }
        while adjusted.cut.footnotes > 0, notes[adjusted.cut.footnotes - 1].reservation.isWaiting {
            adjusted.cut.footnotes -= 1
        }
        let held = notes[adjusted.cut.footnotes..<seen]
        if let note = held.first, !allowsWaiting || adjusted.cut.footnotes == 0 { throw note.unsupportedSplit }
        if !allowsWaiting, let note = notes.prefix(adjusted.cut.footnotes).last, note.reservation.prefix != nil {
            throw note.unsupportedSplit
        }
        point = adjusted
        // Only waiting insertions encountered before best_page_break
        // enter TeX's hold list. The later contribution suffix does not.
        heldInsertionCount = Int64(held.count)
        heldMarkIDs = try held.filter(\.migratedFromLine).map { note in
            guard let material = note.material else { throw note.unsupportedSplit }
            return material.box.id
        }
        var carried = Array(notes.dropFirst(adjusted.cut.footnotes))
        // The original marks for just these notes belong to the shipped
        // line. Later notes still have their original callers in the suffix.
        for i in 0..<held.count {
            carried[i].origin = .vertical
            carried[i].reservation = .whole
        }
        carriedNotes = carried
    }
}
