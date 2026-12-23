/// Executing a macro at output time can change the register values it
/// reads. Replaying the exported events has no macro environment, so keep
/// the exact products of the original output routine on the engine result.
struct PageOutputRecords: Sendable {
    var runningHeads: [Int: RunningPageMaterial] = [:]
    var columnTops: [TeXGlue] = []
    var footnoteSeparators: [FootnoteSeparator] = []
    var heldFootnotes: [HeldFootnoteAdmission] = []
    var nativeColumns: [Int: RecordedNativeColumn] = [:]
    var balances: [Int: ColumnBalanceSettings] = [:]
    var flushes: [Int: FlushColumnSettings] = [:]
    var columnRuleColors: [Int: DVIColorSpecial] = [:]
    // A document-only job records that a helper ran without retaining
    // a second copy of its paint. That partial stream cannot be replayed.
    var nativeColumnCount = 0
    var nativeColumnSourceChanged = false
}

/// Native helpers consume a real, single-column box. Replaying a column
/// never re-executes a helper or reuses a write ID from the original job.
struct RecordedNativeColumn: Sendable {
    struct Selection: Equatable, Sendable {
        let sheet: Int
        let number: Int64
        let profile: BarenFontProfile
        let penalty: Int64
        let goal: Int64
        let total: Int64
        let shrink: Int64
        let boxes: Int
        let footnotes: Int
        let runs: Int
        let rules: Int
        let anchors: Int
        let marks: Int
        let writes: Int
    }

    let selection: Selection
    let packed: PackedNativeColumn
    let removedMarkers: Bool
}

/// Running heads belong to physical sheets. Each call to packPage takes
/// one column top (including empty columns). Only a nonempty, unheld
/// set of footnotes consumes a separator.
/// Each channel may have a live producer independently of the others.
struct PageOutputHistory {
    private(set) var records = PageOutputRecords()
    private var nextTop = 0
    private var nextSeparator = 0
    private var nextAdmission: Int?
    private var replayedColumns: Int?
    private var replayedBalances = 0

    var replaysBalancedPages: Bool {
        replayedColumns != nil && (!records.balances.isEmpty || !records.flushes.isEmpty)
    }

    func replaysFlush(sheet: Int) -> Bool { replayedColumns != nil && records.flushes[sheet] != nil }

    mutating func columnRuleColor(sheet: Int, live: DVIColorSpecial?) -> DVIColorSpecial? {
        if let live { records.columnRuleColors[sheet] = live }
        return records.columnRuleColors[sheet]
    }

    mutating func takeFlush(sheet: Int, live: FlushColumnSettings?) -> FlushColumnSettings? {
        if let live { records.flushes[sheet] = live }
        guard let settings = records.flushes[sheet] else { return nil }
        if replayedColumns != nil { replayedBalances += 1 }
        return settings
    }

    mutating func shouldBalance(sheet: Int, live: ColumnBalanceSettings?) -> Bool {
        if let live { records.balances[sheet] = live }
        return records.balances[sheet] != nil
    }

    mutating func takeBalance(sheet: Int) -> ColumnBalanceSettings? {
        guard let settings = records.balances[sheet] else { return nil }
        if replayedColumns != nil { replayedBalances += 1 }
        return settings
    }

    mutating func prepareReplay(_ source: PageOutputRecords, liveHeads: Bool,
                                liveTops: Bool, liveSeparators: Bool, liveAdmissions: Bool) {
        // A layout can resume partway through its event stream. Keep the
        // cursor positions and the values its live callbacks already made.
        if !liveHeads { records.runningHeads = source.runningHeads }
        if !liveTops { records.columnTops = source.columnTops }
        if !liveSeparators { records.footnoteSeparators = source.footnoteSeparators }
        if !liveAdmissions {
            records.heldFootnotes = source.heldFootnotes
            if nextAdmission == nil { nextAdmission = 0 }
        }
    }

    mutating func prepareColumnReplay(_ source: PageOutputRecords) throws {
        guard !source.nativeColumnSourceChanged else {
            throw BarenError("Cannot replay native columns after editing their source events")
        }
        guard source.nativeColumnCount == source.nativeColumns.count else {
            throw BarenError("Missing native column at page output")
        }
        records.nativeColumnCount = source.nativeColumnCount
        records.nativeColumns = source.nativeColumns
        records.balances = source.balances
        records.flushes = source.flushes
        records.columnRuleColors = source.columnRuleColors
        if replayedColumns == nil { replayedColumns = 0 }
    }

    mutating func record(_ column: PackedNativeColumn, for selection: RecordedNativeColumn.Selection,
                         retain: Bool) throws {
        records.nativeColumnCount += 1
        guard retain else { return }
        guard records.nativeColumns[selection.sheet] == nil else {
            throw BarenError("Repeated native column on the same physical sheet")
        }
        let paint = try column.forReplay()
        records.nativeColumns[selection.sheet] = RecordedNativeColumn(
            selection: selection, packed: paint, removedMarkers: column.page.rules.count != paint.page.rules.count)
    }

    func removedColumnMarkers(at sheet: Int) -> Bool {
        replayedColumns != nil && records.nativeColumns[sheet]?.removedMarkers == true
    }

    func hasReplayColumn(at sheet: Int) -> Bool {
        replayedColumns != nil && records.nativeColumns.keys.contains(sheet)
    }

    mutating func replayColumn(_ selection: RecordedNativeColumn.Selection) throws -> PackedNativeColumn {
        guard let replayedColumns, let column = records.nativeColumns[selection.sheet],
              column.selection == selection else {
            throw BarenError("Mismatched native column at page output")
        }
        self.replayedColumns = replayedColumns + 1
        return column.packed
    }

    func validateReplay() throws {
        if replayedColumns != nil, replayedBalances != records.balances.count + records.flushes.count {
            throw BarenError("Unused balanced column at page output")
        }
        if let replayedColumns, replayedColumns != records.nativeColumns.count {
            throw BarenError("Unused native column at page output")
        }
        if let nextAdmission, nextAdmission != records.heldFootnotes.count {
            throw BarenError("Unused held footnote register observation")
        }
    }

    /// One observation per returned insertion list, including consecutive
    /// clears of the same box. Only the first note reserves the class skip.
    mutating func readmissionRegisters(for notes: [ColumnFootnote], live: FootnoteRegisters?) throws -> FootnoteRegisters? {
        guard let note = notes.first else { return nil }
        guard let source = note.insertion else {
            // Synthetic leadingFootnote events have no register identity.
            guard notes.allSatisfy({ $0.insertion == nil }) else {
                throw BarenError("Mixed held footnote sources")
            }
            return nil
        }
        guard notes.allSatisfy({ $0.insertion?.register == source.register }) else {
            throw BarenError("Mixed held footnote registers")
        }
        if let nextAdmission {
            guard nextAdmission < records.heldFootnotes.count else {
                throw BarenError("Missing held footnote register observation")
            }
            let observed = records.heldFootnotes[nextAdmission]
            guard observed.ordinal == nextAdmission, observed.firstBoxID == source.box.id, observed.count == notes.count,
                  observed.registers.register == source.register else {
                throw BarenError("Mismatched held footnote register observation")
            }
            self.nextAdmission = nextAdmission + 1
            return observed.registers
        }
        guard let live, live.register == source.register, live.emptyBox else {
            throw EngineDiagnostic(point: note.source,
                reason: "A redefined, scaled or occupied held footnote register is unsupported")
        }
        records.heldFootnotes.append(HeldFootnoteAdmission(
            ordinal: records.heldFootnotes.count, firstBoxID: source.box.id, count: notes.count, registers: live))
        return live
    }

    subscript(headAt index: Int) -> RunningPageMaterial? {
        get { records.runningHeads[index] }
        set { records.runningHeads[index] = newValue }
    }

    mutating func columnTop(_ live: TeXGlue?) -> TeXGlue {
        if let live {
            records.columnTops.append(live)
            return live
        }
        guard nextTop < records.columnTops.count else { return TeXGlue() }
        defer { nextTop += 1 }
        return records.columnTops[nextTop]
    }

    mutating func separator(_ live: FootnoteSeparator?) -> FootnoteSeparator {
        if let live {
            records.footnoteSeparators.append(live)
            return live
        }
        // Earlier producers emitted leading insertions only for classes
        // whose footnote separator was known to be empty.
        guard nextSeparator < records.footnoteSeparators.count else { return FootnoteSeparator() }
        defer { nextSeparator += 1 }
        return records.footnoteSeparators[nextSeparator]
    }
}
