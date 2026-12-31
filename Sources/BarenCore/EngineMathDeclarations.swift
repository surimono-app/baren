// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-kernel-math.md for original sources, changes, and maintenance.

// NFSS uses class + family + slot in the same 15-bit math character TeX
// exposes through \mathchardef. The defaults here are for the OT1 CM format.
extension EngineJob {
    static let mathFamilies = ["operators": 0, "letters": 1, "symbols": 2, "largesymbols": 3]
    static let mathClasses = ["mathord": 0, "mathop": 1, "mathbin": 2, "mathrel": 3,
                              "mathopen": 4, "mathclose": 5, "mathpunct": 6, "mathalpha": 7]

    static func formatMathCode(_ character: Int) -> Int {
        switch character {
        case 65...90, 97...122: return 0x7100 + character
        case 48...57: return 0x7000 + character
        case 32, 39, 95: return 0x8000
        default:
            return [33: 0x5021, 40: 0x4028, 41: 0x5029, 42: 0x2203, 43: 0x202b,
                    44: 0x613b, 45: 0x2200, 46: 0x013a, 47: 0x013d, 58: 0x303a,
                    59: 0x603b, 60: 0x313c, 61: 0x303d, 62: 0x313e, 63: 0x503f,
                    91: 0x405b, 92: 0x026e, 93: 0x505d, 124: 0x026a][character] ?? character
        }
    }

    static let formatDelCodes = [40: 0x028300, 41: 0x029301, 46: 0, 47: 0x02f30e, 60: 0x26830a,
                                 62: 0x26930b, 91: 0x05b302, 92: 0x26e30f, 93: 0x05d303, 124: 0x26a30c]

    func eightBitCharacterCode(deferBranchAt depth: Int? = nil) throws -> Int {
        let value = try integer(deferBranchAt: depth)
        guard (0...255).contains(value) else { throw fail("Expected an eight-bit character code") }
        return value
    }

    func assignMathCode(_ code: Int, to index: Int, delimiter: Bool, global: Bool) throws {
        if delimiter {
            guard code <= 0xff_ffff else { throw fail("Delimiter code exceeds 24 bits") }
            state.delCodes[index] = code
            if global { for i in saved.indices { saved[i].delCodes[index] = code } }
        } else {
            guard (0...0x8000).contains(code) else { throw fail("Math code outside 0...32768") }
            state.mathCodes[index] = code
            if global { for i in saved.indices { saved[i].mathCodes[index] = code } }
        }
    }

    func declareMathAccent() throws {
        guard !document else { throw fail("DeclareMathAccent can be used only in the preamble") }
        let target = try argument()
        guard target.count == 1, let name = target[0].symbol.name, !name.isEmpty else {
            throw fail("Expected a math accent control sequence")
        }
        let type = try argument()
        let cls = try declaredMathClass(type)
        let familyName = try textArg()
        let family = try mathFamily(named: familyName)
        guard (0...15).contains(family) else { throw fail("Math accent family exceeds four bits") }
        let slot = try scanArgument(argument()) { try eightBitCharacterCode() }
        let symbol = target[0].symbol
        let hidden = controlToken(name + " ")
        // The format searches the printed meaning of the robust command.
        // amsmath installs \mathaccentV in place of the kernel primitive.
        let replacing = !availableForDefinition(hidden.symbol)
        if replacing {
            guard try meaning(of: hidden).contains("mathaccent") else {
                throw fail("Math accent implementation is already defined: " + name)
            }
        } else if !availableForDefinition(symbol) {
            throw fail("Math accent is already defined: " + name)
        }
        let setter = controlToken("set@mathaccent")
        if isDefined(setter.symbol) {
            // Keep a package's setter on the input stack. Pass the symbol
            // register, the control sequence, the original class argument
            // and two hex digits. Its own \xdef and \MakeRobust take effect.
            let hex = String(slot, radix: 16, uppercase: true)
            let digits = symbolList((slot < 16 ? "0" : "") + hex, point)
            let open = TeXToken(symbol: .character("{", 1), point: point)
            let close = TeXToken(symbol: .character("}", 2), point: point)
            beginGroup(.semiSimple, semi: true)
            if replacing { assign(hidden.symbol, .undefined, global: false) }
            var tokens = [setter, controlToken("sym" + familyName), target[0], open]
            tokens += type + [close, open] + digits + [close, controlToken("endgroup")]
            try push(tokens)
            return
        }
        let value = cls << 12 | family << 8 | slot
        let code = String(value, radix: 16, uppercase: true)
        let digits = "\"" + String(repeating: "0", count: 4 - code.count) + code
        let body = [controlToken("mathaccent")] + symbolList(digits, point) + [controlToken("relax")]
        let macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        installRobust(symbol, meaning: .macro(macro), global: true)
    }

    func declareMathSymbol() throws {
        guard !document else { throw fail("DeclareMathSymbol can be used only in the preamble") }
        let target = try argument()
        let type = try argument()
        let familyName = try textArg()
        let family = try mathFamily(named: familyName)
        let cls = try declaredMathClass(type)
        let slot = try scanArgument(argument()) { try eightBitCharacterCode() }
        guard (0...7).contains(cls), target.count == 1 else { throw fail("Invalid math symbol declaration") }
        let symbol = target[0].symbol
        let value = cls << 12 | family << 8 | slot
        if symbol.name != nil {
            if !availableForDefinition(symbol), Self.mathSymbolCanBeRedeclared(getMeaning(target[0]), name: symbol.name!) == false {
                throw fail("Math symbol is already defined: " + symbol.notation)
            }
            assign(symbol, .mathCharacterConstant(value), global: true)
        } else if let text = symbol.literal, let scalar = text.unicodeScalars.first, scalar.value < 256 {
            try assignMathCode(value, to: Int(scalar.value), delimiter: false, global: true)
        } else { throw fail("Expected a math symbol control sequence or eight-bit character") }
    }

    func declaredMathClass(_ tokens: [TeXToken]) throws -> Int {
        if tokens.count == 1, let name = tokens[0].symbol.name, let index = Self.mathClasses[name] { return index }
        let index = try scanArgument(tokens) { try integer() }
        guard (0...7).contains(index) else { throw fail("Unknown math atom class") }
        return index
    }

    private static func mathSymbolCanBeRedeclared(_ meaning: TeXMeaning?, name: String) -> Bool {
        if case .mathCharacterConstant? = meaning { return true }
        return meaning == nil && (MathSymbol.named[name] != nil || LargeMathOperator.named[name] != nil)
    }
}
