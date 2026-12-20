// A group saves the whole TeX state. In a document with thousands of
// definitions, changing one local meaning must not copy every macro body.
// Two levels of copy-on-write directories keep both the lookup cost and
// the first local assignment small. Only one row and bucket detach along
// with the outer directory, even in a format containing thousands of macros.
// The partition uses the same Hashable equivalence as TeXSymbol lookup.
// Bucket positions and iteration order are local to this process.
struct TeXDefinitions {
    var pickupProbe: MathPickupProbe?
    // This table and its saved copies may share a checked set. A write
    // invalidates only the copy being changed, even for a global assignment.
    var checkedPickupInputs: MathPickupInputs?
    private typealias Bucket = [TeXSymbol: TeXMeaning]
    private static let bits = 5
    private static let side = 1 << bits
    private var rows = Array(repeating: Array(repeating: Bucket(), count: side), count: side)

    private static func address(_ key: TeXSymbol) -> (Int, Int) {
        let hash = key.hashValue
        return ((hash >> bits) & (side - 1), hash & (side - 1))
    }

    func lookup(_ key: TeXSymbol, skipped: Bool) -> TeXMeaning? {
        pickupProbe?.read(key, skipped: skipped)
        let (row, column) = Self.address(key)
        return rows[row][column][key]
    }

    subscript(key: TeXSymbol) -> TeXMeaning? {
        get { lookup(key, skipped: false) }
        set {
            pickupProbe?.write(key)
            if checkedPickupInputs?.symbols.contains(key) == true { checkedPickupInputs = nil }
            let (row, column) = Self.address(key)
            rows[row][column][key] = newValue
        }
    }

    @discardableResult
    mutating func removeValue(forKey key: TeXSymbol) -> TeXMeaning? {
        pickupProbe?.reject()
        checkedPickupInputs = nil
        let (row, column) = Self.address(key)
        return rows[row][column].removeValue(forKey: key)
    }

    mutating func fillMissing(from defaults: TeXDefinitions) {
        pickupProbe?.reject()
        checkedPickupInputs = nil
        for i in rows.indices {
            for j in rows[i].indices where !defaults.rows[i][j].isEmpty {
                if rows[i][j].isEmpty {
                    rows[i][j] = defaults.rows[i][j]
                } else {
                    rows[i][j].merge(defaults.rows[i][j]) { existing, _ in existing }
                }
            }
        }
    }

    var entries: some Sequence<(key: TeXSymbol, value: TeXMeaning)> {
        rows.joined().joined()
    }
}
