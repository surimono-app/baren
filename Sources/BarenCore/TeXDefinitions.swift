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
    // A small shared vocabulary. The spelling remains on the token. Zero
    // always takes the general table path. All slots are writable meanings.
    private static let commandNames = [
        "def", "gdef", "edef", "xdef", "let", "futurelet", "chardef", "long", "global", "protected",
        "expandafter", "noexpand", "relax", "csname", "endcsname", "the", "number", "string", "meaning",
        "unexpanded", "detokenize", "begingroup", "endgroup", "if", "ifcat", "ifx", "ifnum", "ifdim",
        "ifcase", "ifcsname", "ifdefined", "iftrue", "iffalse", "ifhmode", "ifvmode", "else", "or", "fi",
        "numexpr", "dimexpr", "catcode", "escapechar", "advance", "multiply", "divide", "afterassignment",
        "count", "dimen", "toks", "skip", "font", "fontdimen", "hyphenchar", "skewchar", "kern",
        "ht", "wd", "dp", "hbox", "vbox", "setbox", "box", "copy", "par", "space",
        "z@", "p@", "@ne", "m@ne", "@empty", "count@", "dimen@", "toks@", "@tempcnta", "@tempcntb"
    ]
    private static let commandIDs = Dictionary(uniqueKeysWithValues:
        commandNames.enumerated().map { ($0.element, UInt16($0.offset + 1)) })

    static func commandID(_ key: TeXSymbol) -> UInt16 {
        guard case .control(let name) = key else { return 0 }
        return commandIDs[name] ?? 0
    }

    // Keep the symbol table authoritative for enumeration and non-token
    // accesses. Each table owns its projections, including absent and
    // explicitly undefined bindings. They follow the same group snapshots.
    private var direct = [TeXMeaning?](repeating: nil, count: commandNames.count + 1)

    // An absent binding is distinct from an explicit undefined meaning.
    // During pickup observation every ordinary read must reach the probe.
    func allUnbound(_ ids: [UInt16]) -> Bool {
        guard pickupProbe == nil else { return false }
        for id in ids where id == 0 || direct[Int(id)] != nil { return false }
        return true
    }

    func lookup(_ token: TeXToken, skipped: Bool) -> TeXMeaning? {
        if token.commandID == 0 { return lookup(token.symbol, skipped: skipped) }
        pickupProbe?.read(token.symbol, skipped: skipped)
        return direct[Int(token.commandID)]
    }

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
            let slot = Self.commandID(key)
            if slot != 0 { direct[Int(slot)] = newValue }
        }
    }

    @discardableResult
    mutating func removeValue(forKey key: TeXSymbol) -> TeXMeaning? {
        pickupProbe?.reject()
        checkedPickupInputs = nil
        let (row, column) = Self.address(key)
        let slot = Self.commandID(key)
        if slot != 0 { direct[Int(slot)] = nil }
        return rows[row][column].removeValue(forKey: key)
    }

    mutating func fillMissing(from defaults: TeXDefinitions) {
        pickupProbe?.reject()
        checkedPickupInputs = nil
        for i in direct.indices where direct[i] == nil { direct[i] = defaults.direct[i] }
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

    // Standard output checks the bindings of layout registers across a
    // real group. Scan only the tags of other commands, without creating
    // iterators for the flattened sequence or collecting every binding.
    func includeLayoutRegisters(in keys: inout Set<TeXSymbol>) {
        for row in rows {
            for bucket in row {
                for (symbol, meaning) in bucket {
                    switch meaning {
                    case .dimensionRegister, .skipRegister: keys.insert(symbol)
                    default: break
                    }
                }
            }
        }
    }

    var entries: some Sequence<(key: TeXSymbol, value: TeXMeaning)> {
        rows.joined().joined()
    }
}
