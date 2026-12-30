/// A key compares complete levels in order. In particular an accent on
/// the first letter must not outweigh a later difference in base letters.
struct BibliographyKey: Equatable {
    enum Failure: Error { case table, size, total, work }
    private(set) var primary: [UInt16] = []
    private(set) var secondary: [UInt16] = []
    private(set) var tertiary: [UInt16] = []
    private(set) var fourth: [UInt16] = []

    private typealias Table = BibliographyWeights
    private typealias Unit = CanonicalUnicode.Unit
    static let fieldLimit = 16_384
    static let elementLimit = 65_536

    /// Use non-ignorable weights, with the reference's optional case ordering.
    /// The caller supplies cancellation and deadline checks for the whole job.
    init(_ field: String, collation: BibliographyCollation = .standard,
         upperFirst: Bool, checkpoint: () throws -> Void) throws {
        var allowance = Self.elementLimit
        try self.init(field, collation: collation, upperFirst: upperFirst,
                      remainingTotal: &allowance, checkpoint: checkpoint)
    }

    // Count even fully ignorable elements against the job, without
    // including that accounting in the value of the key.
    init(_ field: String, collation: BibliographyCollation, upperFirst: Bool,
         remainingTotal: inout Int, checkpoint: () throws -> Void) throws {
        let units: [Unit]
        do {
            units = try CanonicalUnicode.collationUnits(field, limit: Self.fieldLimit, checkpoint: checkpoint)
        } catch CanonicalUnicode.Failure.limit {
            throw Failure.size
        }
        guard Table.available else { throw Failure.table }
        var remaining = Self.elementLimit
        var scan = Scanner(units: units, collation: collation, budget: 64 * units.count + 256)
        while let match = try scan.next(checkpoint: checkpoint) {
            try match.apply { element in
                guard remaining > 0 else { throw Failure.size }
                guard remainingTotal > 0 else { throw Failure.total }
                remaining -= 1
                remainingTotal -= 1
                if element.primary != 0 { primary.append(element.primary) }
                if element.secondary != 0 { secondary.append(element.secondary) }
                if element.tertiary != 0 {
                    tertiary.append(upperFirst ? Self.upper(element.tertiary) : element.tertiary)
                }
                if element.fourth != 0 { fourth.append(element.fourth) }
            }
        }
        try checkpoint()
    }

    // Swap case ranges, not arbitrary Unicode scalars. This also covers
    // presentation forms and the paired weights 0x1C and 0x1D.
    private static func upper(_ value: UInt16) -> UInt16 {
        switch value {
        case 2...6: return value + 6
        case 8...12: return value - 6
        case 28: return 29
        case 29: return 28
        default: return value
        }
    }

    private struct Scanner {
        let units: [Unit]
        let collation: BibliographyCollation
        var budget: Int
        var position = 0
        var links: [Int] = []
        var runEnds: [Int] = []

        mutating func charge(_ checkpoint: () throws -> Void) throws {
            guard budget > 0 else { throw Failure.work }
            if budget.isMultiple(of: 256) { try checkpoint() }
            budget -= 1
        }

        // An out-of-order match removes one mark. Link to its successor
        // and shorten traversed paths so that another search starting
        // at the same run need not walk all the removed marks again.
        // A zero link always denotes a live position.
        mutating func live(_ start: Int, _ checkpoint: () throws -> Void) throws -> Int {
            guard !links.isEmpty else { return start }
            var i = start
            while i < links.count, links[i] != 0 {
                try charge(checkpoint)
                let successor = links[i]
                if successor < links.count, links[successor] != 0 { links[i] = links[successor] }
                i = links[i]
            }
            return i
        }

        mutating func next(checkpoint: () throws -> Void) throws -> Table.Match? {
            position = try live(position, checkpoint)
            guard position < units.count else { return nil }
            try charge(checkpoint)
            let first = units[position].scalar.value
            position += 1
            guard position < units.count, collation.canContract(first) else { return collation.single(first) }

            // The longest sequence in this DUCET has three scalars. Test
            // complete triples even when the two-scalar prefix has no entry.
            let second = try live(position, checkpoint)
            guard second < units.count else { return collation.single(first) }
            let b = units[second].scalar.value
            let third = try live(second + 1, checkpoint)
            if third < units.count, units[third].scalar.value != 0,
               let match = collation.sequence(first, b, units[third].scalar.value) {
                position = third + 1
                return match
            }
            if let pair = collation.sequence(first, b) {
                position = second + 1
                if let longer = try extensionMatch(first, b, after: second, checkpoint: checkpoint) {
                    return longer
                }
                return pair
            }
            if let pair = try extensionMatch(first, nil, after: second - 1, checkpoint: checkpoint) {
                return pair
            }
            return collation.single(first)
        }

        // A non-starter following the sequence can match across lower
        // combining classes. An intervening starter or equal class blocks it.
        // Only the matched mark disappears. Other marks are still emitted.
        mutating func extensionMatch(_ a: UInt32, _ b: UInt32?, after index: Int,
                                     checkpoint: () throws -> Void) throws -> Table.Match? {
            var i = index + 1
            while i < units.count {
                try charge(checkpoint)
                i = try live(i, checkpoint)
                guard i < units.count else { break }
                let unit = units[i]
                if unit.order == 0 { break }
                let value = unit.scalar.value
                let found: Table.Match?
                if let b { found = collation.sequence(a, b, value) }
                else { found = collation.sequence(a, value) }
                if let found {
                    if links.isEmpty { links = [Int](repeating: 0, count: units.count) }
                    links[i] = i + 1
                    return found
                }
                // NFD puts equal classes together. Index a repeated run
                // once so a long string of Tibetan vowel signs cannot
                // induce a quadratic series of unsuccessful lookaheads.
                if runEnds.isEmpty, i + 1 < units.count, units[i + 1].order == unit.order {
                    runEnds = [Int](repeating: 0, count: units.count)
                    var end = units.count
                    for j in units.indices.reversed() {
                        if j.isMultiple(of: 256) { try checkpoint() }
                        if j + 1 < units.count && units[j].order != units[j + 1].order { end = j + 1 }
                        runEnds[j] = end
                    }
                }
                i = runEnds.isEmpty ? i + 1 : runEnds[i]
            }
            return nil
        }
    }
}
