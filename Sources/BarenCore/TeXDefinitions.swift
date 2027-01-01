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
    // Reserve the first nonzero slots for reads which may require a
    // page-count record in the aux file. This is a property of the name,
    // independent of its current meaning (including an absent definition).
    static let lastPageNames = ["PreviousTotalPages", "@abspage@last"]
    private static let commandNames = lastPageNames + [
        "def", "gdef", "edef", "xdef", "let", "futurelet", "chardef", "long", "global", "protected",
        "expandafter", "noexpand", "relax", "csname", "endcsname", "the", "number", "string", "meaning",
        "unexpanded", "detokenize", "begingroup", "endgroup", "if", "ifcat", "ifx", "ifnum", "ifdim",
        "ifcase", "ifcsname", "ifdefined", "iftrue", "iffalse", "ifhmode", "ifvmode", "else", "or", "fi",
        "numexpr", "dimexpr", "catcode", "escapechar", "advance", "multiply", "divide", "afterassignment",
        "count", "dimen", "toks", "skip", "font", "fontdimen", "hyphenchar", "skewchar", "kern",
        "ht", "wd", "dp", "hbox", "vbox", "setbox", "box", "copy", "par", "space",
        "z@", "p@", "@ne", "m@ne", "@empty", "count@", "dimen@", "toks@", "@tempcnta", "@tempcntb"
    ]
    private static let commandIDs: [String: UInt16] = {
        precondition(commandNames.count < Int(bucketFlag) && bits * 2 < UInt16.bitWidth)
        return Dictionary(uniqueKeysWithValues:
            commandNames.enumerated().map { ($0.element, UInt16($0.offset + 1)) })
    }()

    static func commandID(_ key: TeXSymbol) -> UInt16 {
        guard case .control(let name) = key else { return 0 }
        return commandIDs[name] ?? 0
    }

    // This process-local hint fits the existing two-byte token field.
    // It selects either a direct slot or a bucket, never a meaning.
    // The bucket still compares the full symbol, including on collisions.
    private static let bucketFlag: UInt16 = 0x8000

    static func lookupCode(_ key: TeXSymbol) -> UInt16 {
        guard case .control(let name) = key else { return 0 }
        if let id = commandIDs[name] { return id }
        return bucketFlag | UInt16(key.hashValue & (side * side - 1))
    }

    static func directID(_ code: UInt16) -> UInt16 {
        code & bucketFlag == 0 ? code : 0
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
        let code = token.lookupCode
        if code == 0 { return lookup(token.symbol, skipped: skipped) }
        pickupProbe?.read(token.symbol, skipped: skipped)
        if code & Self.bucketFlag == 0 { return direct[Int(code)] }
        let (row, column) = Self.address(hash: Int(code))
        return rows[row][column][token.symbol]
    }

    private static let bits = 5
    private static let side = 1 << bits
    private var rows = Array(repeating: Array(repeating: Bucket(), count: side), count: side)

    private static func address(_ key: TeXSymbol) -> (Int, Int) {
        address(hash: key.hashValue)
    }

    private static func address(hash: Int) -> (Int, Int) {
        return ((hash >> bits) & (side - 1), hash & (side - 1))
    }

    func lookup(_ key: TeXSymbol, skipped: Bool) -> TeXMeaning? {
        pickupProbe?.read(key, skipped: skipped)
        return peek(key)
    }

    // Experimental Lua queries do not participate in a TeX pickup probe.
    func peek(_ key: TeXSymbol) -> TeXMeaning? {
        let (row, column) = Self.address(key)
        return rows[row][column][key]
    }

    // One global assignment updates the current table and each saved
    // group. Only the key's address is shared. Every table supplies its
    // own previous meaning and keeps its own probes and invalidations.
    struct Destination {
        let symbol: TeXSymbol
        fileprivate let xeSlot: XeCharacterRun.Origin
        fileprivate let row: Int
        fileprivate let column: Int
        fileprivate let slot: Int

        init(_ symbol: TeXSymbol, xeSlot: XeCharacterRun.Origin = .literal) {
            self.symbol = symbol
            self.xeSlot = xeSlot
            (row, column) = TeXDefinitions.address(symbol)
            slot = Int(TeXDefinitions.commandID(symbol))
        }
    }

    // A let-bound replay is still an ordinary character for \ifx,
    // \meaning and scanning. Keep its rendering metadata in the same
    // scope as the binding, including direct writes and restoration.
    private(set) var xeSlotAliases: [TeXSymbol: XeCharacterRun.Origin] = [:]

    @discardableResult
    mutating func replace(_ target: Destination, with value: TeXMeaning?,
                          observingPrevious: Bool = false) -> TeXMeaning? {
        let key = target.symbol
        if target.xeSlot != .literal {
            xeSlotAliases[key] = target.xeSlot
        } else if !xeSlotAliases.isEmpty {
            xeSlotAliases.removeValue(forKey: key)
        }
        if observingPrevious { pickupProbe?.read(key) }
        pickupProbe?.write(key)
        if checkedPickupInputs?.symbols.contains(key) == true { checkedPickupInputs = nil }
        if target.slot != 0 { direct[target.slot] = value }
        if let value {
            return rows[target.row][target.column].updateValue(value, forKey: key)
        }
        return rows[target.row][target.column].removeValue(forKey: key)
    }

    subscript(key: TeXSymbol) -> TeXMeaning? {
        get { lookup(key, skipped: false) }
        set { replace(Destination(key), with: newValue) }
    }

    @discardableResult
    mutating func removeValue(forKey key: TeXSymbol) -> TeXMeaning? {
        if !xeSlotAliases.isEmpty { xeSlotAliases.removeValue(forKey: key) }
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
        for (key, slot) in defaults.xeSlotAliases where self[key] == nil { xeSlotAliases[key] = slot }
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
