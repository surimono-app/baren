/// Executing a macro at output time can change the register values it
/// reads. Replaying the exported events has no macro environment, so keep
/// the exact products of the original output routine on the engine result.
struct PageOutputRecords: Sendable {
    var runningHeads: [Int: RunningPageMaterial] = [:]
    var columnTops: [TeXGlue] = []
    var footnoteSeparators: [FootnoteSeparator] = []
    var heldFootnotes: [HeldFootnoteAdmission] = []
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

    func validateReplay() throws {
        if let nextAdmission, nextAdmission != records.heldFootnotes.count {
            throw BarenError("Unused held footnote register observation")
        }
    }

    /// One observation per returned insertion list, including consecutive
    /// clears of the same box. Only the first note reserves the class skip.
    mutating func heldFootnoteRegisters(for notes: [ColumnFootnote], live: FootnoteRegisters?) throws -> FootnoteRegisters? {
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
