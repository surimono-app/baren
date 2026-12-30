extension MathFormula {
    /// Parse a standalone ASCII formula of at most 4096 bytes, without
    /// dollar signs or macro expansion. Inspect the semantic list through
    /// `items`. Spellings of equivalent commands can be normalized.
    ///
    /// Only fields with a standalone representation are accepted, even
    /// inside an unselected choice. This is not a document parser.
    /// - Experimental: This declaration can change in a minor release.
    public init(parsing source: String) throws {
        try JobDeadline.check()
        guard source.utf8.count <= 4096 else { throw BarenError("Math source exceeds 4096 bytes") }
        guard source.utf8.allSatisfy({ $0 < 128 }) else { throw BarenError("Expected ASCII math source") }
        let bytes = Array(source.utf8)
        for i in bytes.indices.dropFirst() where bytes[i - 1] == 92 {
            switch bytes[i] {
            case 40, 41, 91, 93:
                throw BarenError("Omit LaTeX math mode delimiters from a standalone formula")
            case 46, 47, 60, 62:
                // The expanded-input parser also accepts literal delimiter
                // names. A control symbol such as \> has a different meaning.
                throw BarenError("Unsupported math control symbol: \\" + String(UnicodeScalar(bytes[i])))
            default: break
            }
        }
        var parser = MathParser(bytes: bytes)
        let list = try parser.row(depth: 0, until: .end)
        self.init(try FormulaProjection.row(list))
        // Implicit groups and script wrappers count against the same limits
        // as explicit items. Also reject list instructions in field positions.
        _ = try checkedList()
    }
}

private enum FormulaProjection {
    typealias Item = MathFormula.Item

    // Choose aliases deterministically on every platform. A slot alone
    // cannot identify a symbol: the atom class and extraction text matter.
    private static let symbols: [Int: [(String, String)]] = {
        var result: [Int: [(String, String)]] = [:]
        let names = Set(MathSymbol.named.keys).union(MathDelimiterCode.named.keys)
        for name in names.sorted() {
            let symbol: MathSymbol
            if case .symbol(let fixed)? = MathDelimiterCode.fixed(named: name) { symbol = fixed }
            else if let named = MathSymbol.named[name] { symbol = named }
            else { continue }
            result[symbol.code, default: []].append((symbol.text, name))
        }
        return result
    }()

    private static let delimiters = MathDelimiterCode.named.sorted { $0.key < $1.key }
    private static let operators = LargeMathOperator.named.sorted { $0.key < $1.key }
    private static let accents = MathAccent.named.sorted { $0.key < $1.key }

    private static func delimiter(_ code: MathDelimiterCode) throws -> String {
        guard let match = delimiters.first(where: { $0.value == code.value }) else {
            throw BarenError("Unsupported standalone delimiter code")
        }
        return match.key
    }

    static func row(_ items: [MathItem]) throws -> [Item] {
        try items.map(field)
    }

    private static func field(_ item: MathItem) throws -> Item {
        try JobDeadline.check()
        switch item {
        case .glyph(let byte):
            return .character(Character(UnicodeScalar(byte)))
        case .symbol(let symbol):
            if symbol.code == 34 || symbol.code == 96 {
                return .character(Character(UnicodeScalar(symbol.slot)))
            }
            guard symbol.family == (symbol.code >> 8 & 15),
                  let match = symbols[symbol.code]?.first(where: { $0.0.utf8.elementsEqual(symbol.text.utf8) }) else {
                throw BarenError("Unsupported standalone math character code")
            }
            return .symbol(match.1)
        case .group(let body):
            return .group(try row(body))
        case .style(let style):
            switch style {
            case .display: return .style(.display)
            case .text: return .style(.text)
            case .script: return .style(.script)
            case .scriptscript: return .style(.scriptscript)
            }
        case .choice(let branches):
            guard branches.count == 4 else { throw BarenError("Expected four math choice branches") }
            return try .choice(display: row(branches[0]), text: row(branches[1]),
                               script: row(branches[2]), scriptscript: row(branches[3]))
        case .fraction(let top, let bottom, let spec):
            guard case .standard = spec.rule, spec.left.value == 0, spec.right.value == 0 else {
                throw BarenError("Expected a fraction with the default rule and null delimiters")
            }
            return try .fraction(numerator: row(top), denominator: row(bottom))
        case .scripts(let nucleus, let upper, let lower):
            if case .choice = nucleus {
                throw BarenError("Use an explicit empty group for a script after a math choice")
            }
            return try .scripts(field(nucleus), upper: upper.map(field), lower: lower.map(field))
        case .bar(let nucleus, let above):
            return try above ? .overline(field(nucleus)) : .underline(field(nucleus))
        case .largeOperator(let op, let placement):
            guard let name = operators.first(where: { $0.value.slot == op.slot && $0.value.symbol == op.symbol })?.key
            else { throw BarenError("Unsupported standalone large operator") }
            switch placement {
            case .automatic: return .largeOperator(name, limits: .automatic)
            case .side: return .largeOperator(name, limits: .side)
            case .stacked: return .largeOperator(name, limits: .stacked)
            }
        case .accent(let accent, let nucleus):
            guard let match = accents.first(where: {
                $0.value.slot == accent.slot && $0.value.family == accent.family && $0.value.combining == accent.combining
            }) else { throw BarenError("Unsupported standalone accent") }
            return .accent(match.key, try field(nucleus))
        case .radical(let sign, let degree, let body):
            guard sign.value == MathDelimiterCode.squareRoot.value else {
                throw BarenError("Unsupported standalone radical sign")
            }
            return try .radical(index: degree.map(row), body: field(body))
        case .delimited(let left, let body, let right):
            return try .delimited(delimiter(left), row(body), delimiter(right))
        case .space(.named(let space)):
            switch space {
            case .thin: return .space(.thin)
            case .negativeThin: return .space(.negativeThin)
            case .medium: return .space(.medium)
            case .thick: return .space(.thick)
            }
        case .space(.quad(1)): return .space(.quad)
        case .space(.quad(2)): return .space(.doubleQuad)
        case .classed, .operatorNucleus, .smashed, .space, .rule, .penalty, .packed,
             .array, .discretionary, .whatsit:
            throw BarenError("Math instruction has no standalone list representation")
        }
    }
}
