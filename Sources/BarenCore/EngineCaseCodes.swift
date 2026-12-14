// TeX's \uppercase and \lowercase change character codes in an unexpanded
// token list. A zero table entry preserves the original token. Category and
// source location survive the conversion, including for active characters.
extension EngineJob {
    func characterCaseCode(_ index: Int, upper: Bool) -> Int {
        if let explicit = (upper ? state.uppercaseCodes : state.paragraph.lowercaseCodes)[index] { return explicit }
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

    func assignCaseCode(upper: Bool, global: Bool) throws {
        let index = try eightBitCharacterCode()
        try scanOptionalEquals()
        let replacement = try eightBitCharacterCode()
        if upper {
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
