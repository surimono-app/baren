/// How much of a single insertion the current page builder has charged.
/// A break at the end keeps the entire box and changes only the penalty.
/// A prefix is provisional. The original list stays intact until shipout.
enum FootnoteReservation: Sendable {
    case whole
    // A full note remeasured with a sibling at the same caller.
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
    let classHeightBefore: Int64
    let boxCount: Int
    let beforePage: Bool
    let unheldStock: Bool
    let singleColumn: Bool

    func decide(_ note: ColumnFootnote, admitted notes: [ColumnFootnote],
                history: PageBreakHistory) throws -> Decision {
        let first = notes.isEmpty
        if first, note.skip.shrink.order != 0, note.skip.shrink.amountSP != 0 {
            throw EngineDiagnostic(point: note.source, reason: "Infinite shrink in insertion glue")
        }
        let height = note.height + note.depth
        if let prior = notes.last, let split = prior.splitAfterBox {
            // Keep the original list in chronological order. Defer the
            // fit test until the receiving column reads the insertion.
            guard unheldStock, singleColumn, !beforePage, split == boxCount,
                  prior.reservation.prefix == nil, let material = note.material,
                  prior.material?.register == material.register, height <= note.limit,
                  history.finiteInteriorBreak(before: split, footnotes: 0) != nil else {
                throw note.unsupportedSplit
            }
            return .reserve(.waiting(afterBox: split, penalty: prior.insertionPenalty + note.floatCost), skip: 0)
        }
        guard classHeightBefore + height <= note.limit else { throw note.unsupportedSplit }
        let skip = first ? note.skip.widthSP : 0
        // TeX accepts a nonpositive insertion even on an overfull page.
        if height <= 0 || height + skip <= available - used + shrink { return .reserve(.whole, skip: skip) }

        // A lone hbox has no cut before its end. The next legal break
        // competes with earlier ones and a following skip can add shrink.
        if first, note.migratedFromLine, boxCount > 0, unheldStock, singleColumn, note.isLoneHorizontalBox,
           used > available + shrink || (height <= bodyHeight
               && history.finiteInteriorBreak(before: boxCount, footnotes: 0) != nil) {
            return .reserve(.end(afterBox: boxCount), skip: skip)
        }

        // If an earlier break wins, its caller takes the intact note with
        // it. A selected prefix must never be published as a complete note.
        if !beforePage, note.migratedFromLine, !note.singleBox, height <= bodyHeight, unheldStock,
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
}

extension ColumnFootnote {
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
        heldMarkIDs = try held.filter(\.migratedFromLine).map { note in
            guard let material = note.material else { throw note.unsupportedSplit }
            return material.box.id
        }
        var carried = Array(notes.dropFirst(adjusted.cut.footnotes))
        // The original marks for just these notes belong to the shipped
        // line. Later notes still have their original callers in the suffix.
        for i in 0..<held.count { carried[i].migratedFromLine = false }
        carriedNotes = carried
    }
}
