/// Executing a macro at output time can change the register values it
/// reads. Replaying the exported events has no macro environment, so keep
/// the exact products of the original output routine on the engine result.
struct PageOutputRecords: Sendable {
    var runningHeads: [Int: RunningPageMaterial] = [:]
    var columnTops: [TeXGlue] = []
    var footnoteSeparators: [FootnoteSeparator] = []
}

/// Running heads belong to physical sheets. Each call to packPage takes
/// one column top (including empty columns). Only a nonempty, unheld
/// set of footnotes consumes a separator.
/// Each channel may have a live producer independently of the others.
struct PageOutputHistory {
    private(set) var records = PageOutputRecords()
    private var nextTop = 0
    private var nextSeparator = 0

    mutating func prepareReplay(_ source: PageOutputRecords, liveHeads: Bool,
                                liveTops: Bool, liveSeparators: Bool) {
        // A layout can resume partway through its event stream. Keep the
        // cursor positions and the values its live callbacks already made.
        if !liveHeads { records.runningHeads = source.runningHeads }
        if !liveTops { records.columnTops = source.columnTops }
        if !liveSeparators { records.footnoteSeparators = source.footnoteSeparators }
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
