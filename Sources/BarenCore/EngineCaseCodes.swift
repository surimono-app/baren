// Only user assignments above the eight-bit range are stored here. In
// particular these entries are never retained by paragraph events: the
// existing hyphenator looks up the lowercase code of individual bytes.
struct XeTeXCaseOverrides {
    private struct Entry {
        var lower: Int?
        var upper: Int?
    }
    private var entries: [Int: Entry] = [:]
    private var inherited = false

    // One extra table can be retained per inherited scope. Account for
    // the first write, independent of optimizer-dependent ARC lifetimes.
    mutating func beginScope() { inherited = !entries.isEmpty }

    func cost(ofWriting index: Int) -> Int? {
        guard entries.count < 4096 || entries[index] != nil else { return nil }
        return inherited ? entries.count + 1 : 1
    }

    func value(at index: Int, upper: Bool) -> Int? {
        upper ? entries[index]?.upper : entries[index]?.lower
    }

    mutating func assign(_ value: Int, at index: Int, upper: Bool) {
        inherited = false
        if upper { entries[index, default: Entry()].upper = value }
        else { entries[index, default: Entry()].lower = value }
    }
}

// TeX's \uppercase and \lowercase change character codes in an unexpanded
// token list. A zero table entry preserves the original token. Category and
// source location survive the conversion, including for active characters.
extension EngineJob {
    func characterCaseCode(_ index: Int, upper: Bool) -> Int {
        if index > 255, let value = state.wideCaseCodes.value(at: index, upper: upper) { return value }
        if let explicit = (upper ? state.uppercaseCodes : state.paragraph.lowercaseCodes)[index] { return explicit }
        if let format = xeCharacterFormat { return format.caseCode(index, upper: upper) }
        if state.categories.readsLuaScalars { return XeCharacterFormat.latex.caseCode(index, upper: upper) }
        return Self.defaultCaseCode(index, upper: upper)
    }

    static func defaultCaseCode(_ index: Int, upper: Bool) -> Int {
        switch index {
        case 23, 27, 45, 127: return upper ? 0 : index
        case 25, 26: return upper ? index + 48 : index
        case 157: return upper ? 157 : 105
        case 158: return upper ? 208 : 158
        case 65...90, 128...156, 192...223: return upper ? index : index + 32
        case 97...122, 160...188, 224...255: return upper ? index - 32 : index
        default: return 0
        }
    }

    // Both the index and the replacement are character codes. Keep the
    // math- and delimiter-code scanners on their existing slot ranges.
    func caseCodeOperand(deferBranchAt depth: Int? = nil) throws -> Int {
        if usesXeTokens || state.categories.readsLuaScalars {
            return Int(try categoryOperand(deferBranchAt: depth).value)
        }
        return try eightBitCharacterCode(deferBranchAt: depth)
    }

    func assignCaseCode(upper: Bool, global: Bool) throws {
        let index = try caseCodeOperand()
        try scanOptionalEquals()
        let replacement = try caseCodeOperand()
        if index > 255 {
            // A global assignment can copy a table for every open group.
            // Charge the work and check the limits before updating any copy.
            func check(_ table: XeTeXCaseOverrides) throws {
                guard let cost = table.cost(ofWriting: index) else {
                    throw fail("Too many distinct wide character case overrides")
                }
                try spend(cost)
            }
            try check(state.wideCaseCodes)
            if global {
                for i in saved.indices { try check(saved[i].wideCaseCodes) }
                for i in saved.indices { saved[i].wideCaseCodes.assign(replacement, at: index, upper: upper) }
            }
            state.wideCaseCodes.assign(replacement, at: index, upper: upper)
        } else if upper {
            state.uppercaseCodes[index] = replacement
            if global { for i in saved.indices { saved[i].uppercaseCodes[index] = replacement } }
        } else {
            state.paragraph.lowercaseCodes[index] = replacement
            if global { for i in saved.indices { saved[i].paragraph.lowercaseCodes[index] = replacement } }
            emit(.paragraphParameters(state.paragraph))
        }
    }

    func changeTokenCase(upper: Bool) throws {
        let opening = try expandedOperand("opening brace of case conversion")
        try expect(opening, 1, "opening brace of case conversion")
        let converted = try groupBody(storing: true).map { token -> TeXToken in
            let code: Unicode.Scalar
            switch token.symbol {
            case .character(let c, _), .active(let c): code = c
            default: return token
            }
            let replacement = characterCaseCode(Int(code.value), upper: upper)
            guard replacement != 0, let scalar = Unicode.Scalar(replacement) else { return token }
            var result = token
            if case .character(_, let category) = token.symbol { result.symbol = .character(scalar, category) }
            else { result.symbol = .active(scalar) }
            return result
        }
        try push(converted)
    }
}
