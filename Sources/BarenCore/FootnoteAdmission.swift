/// How much of a single insertion the current page builder has charged.
/// A break at the end keeps the entire box and changes only the penalty.
/// A prefix is provisional. The original list stays intact until shipout.
enum FootnoteReservation: Sendable {
    case whole
    case end(afterBox: Int)
    case prefix(afterBox: Int, cut: VerticalBreak)

    var splitAfterBox: Int? {
        switch self {
        case .whole: return nil
        case .end(let position), .prefix(let position, _): return position
        }
    }

    var prefix: VerticalBreak? {
        if case .prefix(_, let cut) = self { return cut }
        return nil
    }

    var penalty: Int64 {
        switch self {
        case .whole: return 0
        case .end: return -PageBreakCost.forbidden
        case .prefix(_, let cut): return cut.penalty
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
        guard notes.last?.splitAfterBox == nil, classHeightBefore + height <= note.limit else {
            throw note.unsupportedSplit
        }
        let skip = first ? note.skip.widthSP : 0
        // TeX accepts a nonpositive insertion even on an overfull page.
        if height <= 0 || height + skip <= available - used + shrink { return .reserve(.whole, skip: skip) }

        // A lone hbox has no cut before its end. The next legal break
        // competes with earlier ones and a following skip can add shrink.
        if first, note.migratedFromLine, boxCount > 0, used > available + shrink,
           unheldStock, singleColumn, note.isLoneHorizontalBox {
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
