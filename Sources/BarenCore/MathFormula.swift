/// A standalone math list. No document, font installation or TeX expansion
/// is required. The list is checked when you call `typeset(_:)`.
///
/// - Experimental: This declaration can change in a minor release.
public struct MathFormula: Sendable {
    public enum Style: Sendable { case display, text, script, scriptscript }
    public enum Limits: Sendable { case automatic, side, stacked }
    public enum Space: Sendable { case thin, negativeThin, medium, thick, quad, doubleQuad }

    /// Names omit the backslash. A group is a single ordinary field,
    /// including when empty. Style, choice and space belong in a list,
    /// not in a single field. Use a group to put a list in a field.
    public indirect enum Item: Sendable, Equatable {
        case character(Character)
        case symbol(String)
        case group([Item])
        case style(Style)
        case choice(display: [Item], text: [Item], script: [Item], scriptscript: [Item])
        case space(Space)
        case fraction(numerator: [Item], denominator: [Item])
        case scripts(Item, upper: Item? = nil, lower: Item? = nil)
        case accent(String, Item)
        case radical(index: [Item]? = nil, body: Item)
        case delimited(String, [Item], String)
        case overline(Item)
        case underline(Item)
        /// Without an override, int and oint take side scripts. Other
        /// operators stack limits in display style only.
        case largeOperator(String, limits: Limits? = nil)
    }

    public let items: [Item]

    public init(_ items: [Item]) {
        self.items = items
    }

    func checkedList() throws -> [MathItem] {
        guard !items.isEmpty else { throw BarenError("Empty math list") }
        var builder = StandaloneMathList()
        return try builder.row(items, depth: 0)
    }

    /// Computer Modern sizes in scaled points, in ascending order.
    public static var supportedSizesSP: [Int64] { MathLayout.stockSizes.keys.sorted() }

    /// Dimensions in TeX scaled points (65536 sp = 1 pt). The three
    /// spacing widths use scaled math units (65536 = 1 mu).
    public struct Settings: Sendable, Equatable {
        public var style: Style
        public var cramped: Bool
        public var sizeSP: Int64
        public var scriptSpaceSP: Int64 = MathParameters.standard.scriptSpaceSP
        public var nullDelimiterSpaceSP: Int64 = MathParameters.standard.nullDelimiterSpaceSP
        public var thinMu: Int64 = MathParameters.standard.thinMu
        public var mediumMu: Int64 = MathParameters.standard.mediumMu
        public var thickMu: Int64 = MathParameters.standard.thickMu

        public init(style: Style = .display, cramped: Bool = false, sizeSP: Int64 = 655360) {
            self.style = style
            self.cramped = cramped
            self.sizeSP = sizeSP
        }
    }

    /// Select the glyph by TFM name and slot. Text is for extraction.
    /// A part of a larger symbol can have empty text.
    public struct Glyph: Sendable, Equatable {
        public let font: String
        public let slot: UInt8
        public let text: String
        public let sizeSP: Int64
        public let advanceSP: Int64
        public let xSP: Int64
        public let ySP: Int64
    }

    /// A filled rectangle with positive dimensions, starting at its top left.
    public struct Rule: Sendable, Equatable {
        public let xSP: Int64
        public let ySP: Int64
        public let widthSP: Int64
        public let heightSP: Int64
    }

    public enum Paint: Sendable, Equatable {
        case glyph(Glyph)
        case rule(Rule)
    }

    /// The formula's baseline starts at (0, 0). Positive y points down.
    /// Paint from first to last, using absolute coordinates in sp.
    public struct Layout: Sendable, Equatable {
        public let widthSP: Int64
        public let ascentSP: Int64
        public let descentSP: Int64
        /// The axis of the initial style, relative to the baseline.
        public let axisYSP: Int64
        public let paint: [Paint]
        /// Root of the placement tree for this formula.
        public let root: Box
    }

    /// Set one unbroken formula with the embedded Computer Modern metrics.
    /// Throws on an unsupported field, font size, dimension or symbol.
    /// Including unselected branches, the entire formula is limited to
    /// 4096 items and 32 levels of nesting.
    public func typeset(_ settings: Settings = Settings()) throws -> Layout {
        try JobDeadline.check()
        guard MathLayout.stockSizes[settings.sizeSP] != nil else {
            throw BarenError("Unsupported Computer Modern math base size")
        }
        guard [settings.scriptSpaceSP, settings.nullDelimiterSpaceSP, settings.thinMu,
               settings.mediumMu, settings.thickMu].allSatisfy({ (-1_073_741_823...1_073_741_823).contains($0) }) else {
            throw BarenError("Math parameters exceed the TeX dimension range")
        }
        let list = try checkedList()
        let parameters = MathParameters(nullDelimiterSpaceSP: settings.nullDelimiterSpaceSP,
                                        scriptSpaceSP: settings.scriptSpaceSP, usesComputerModern: true,
                                        thinMu: settings.thinMu, mediumMu: settings.mediumMu, thickMu: settings.thickMu)
        let metrics = try StockTextFace.select(.regular, at: settings.sizeSP).metrics
        let layout = MathLayout(baseSize: settings.sizeSP, metrics: metrics, parameters: parameters, recordsTree: true)
        let style = settings.style.mathStyle
        let box = try layout.row(list, style: style, cramped: settings.cramped)
        var paint: [Paint] = []
        paint.reserveCapacity(box.paintOrder.count)
        for step in box.paintOrder {
            if paint.count.isMultiple(of: 128) { try JobDeadline.check() }
            switch step.kind {
            case "run":
                let run = box.runs[step.index]
                guard let font = run.texFont, let slot = run.texSlot else {
                    throw BarenError("Missing math font or slot")
                }
                paint.append(.glyph(Glyph(font: font, slot: slot, text: run.text, sizeSP: run.sizeSP,
                                          advanceSP: run.advanceSP, xSP: run.xSP, ySP: run.ySP)))
            case "rule":
                let rule = box.rules[step.index]
                paint.append(.rule(Rule(xSP: rule.xSP, ySP: rule.ySP, widthSP: rule.widthSP, heightSP: rule.heightSP)))
            default:
                throw BarenError("Unsupported standalone math paint operation")
            }
        }
        try JobDeadline.check()
        return Layout(widthSP: box.widthSP, ascentSP: box.ascentSP, descentSP: box.descentSP,
                      axisYSP: -layout.symbolParameter(.axis, style), paint: paint, root: try box.formulaTree())
    }
}

private extension MathFormula.Style {
    var mathStyle: MathStyle {
        switch self {
        case .display: return .display
        case .text: return .text
        case .script: return .script
        case .scriptscript: return .scriptscript
        }
    }
}

// Keep job-only nodes such as deferred operations, captured boxes and
// family overrides out of the standalone interface. Charge every occurrence,
// even when the caller shares arrays or a branch is not selected.
private struct StandaloneMathList {
    typealias Item = MathFormula.Item
    var remaining = 4096

    private func name(_ value: String) throws -> String {
        guard !value.isEmpty, value.utf8.count <= 64, value.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw BarenError("Expected a printable ASCII math name of at most 64 bytes")
        }
        return value
    }

    private func delimiter(_ value: String) throws -> MathDelimiterCode {
        guard let code = MathDelimiterCode.named[try name(value)] else {
            throw BarenError("Unknown math delimiter: " + value)
        }
        return MathDelimiterCode(code)
    }

    mutating func row(_ items: [Item], depth: Int) throws -> [MathItem] {
        guard items.count <= remaining else { throw BarenError("Math list exceeds 4096 items") }
        return try items.map { try field($0, depth: depth, inRow: true) }
    }

    private mutating func field(_ item: Item, depth: Int, inRow: Bool = false) throws -> MathItem {
        try JobDeadline.check()
        guard depth <= 32 else { throw BarenError("Math nesting exceeds 32 levels") }
        guard remaining > 0 else { throw BarenError("Math list exceeds 4096 items") }
        remaining -= 1
        let next = depth + 1
        switch item {
        case .character(let character):
            guard let byte = character.asciiValue, MathParser.isLiteral(byte) else {
                throw BarenError("Expected an ASCII math character")
            }
            return byte == 34 || byte == 96 ? MathSymbol.decoded(Int(byte)) : .glyph(byte)
        case .symbol(let value):
            if let fixed = MathDelimiterCode.fixed(named: try name(value)) { return fixed }
            guard let symbol = MathSymbol.named[value] else { throw BarenError("Unknown math symbol: " + value) }
            return .symbol(symbol)
        case .group(let body):
            let group = MathItem.group(try row(body, depth: next))
            return inRow ? group.ungroupedAccent : group
        case .style, .choice, .space:
            guard inRow else { throw BarenError("Expected a math field, use a group for a list") }
            return try listNode(item, depth: next)
        case .fraction(let top, let bottom):
            return try .fraction(row(top, depth: next), row(bottom, depth: next), FractionLayout())
        case .scripts(let base, let upper, let lower):
            guard upper != nil || lower != nil else { throw BarenError("Missing subscript or superscript") }
            if case .scripts = base { throw BarenError("Group a scripted field before attaching another script") }
            let nucleus = try field(base, depth: next).ungroupedAccent
            let sup = try upper.map { try field($0, depth: next) }
            let sub = try lower.map { try field($0, depth: next) }
            if case .scripts(let accent, let existingUpper, let existingLower) = nucleus {
                guard sup == nil || existingUpper == nil else { throw BarenError("Duplicate superscript") }
                guard sub == nil || existingLower == nil else { throw BarenError("Duplicate subscript") }
                return .scripts(accent, upper: sup ?? existingUpper, lower: sub ?? existingLower)
            }
            return .scripts(nucleus, upper: sup, lower: sub)
        case .accent(let value, let body):
            guard let accent = MathAccent.named[try name(value)] else { throw BarenError("Unknown math accent: " + value) }
            return .accent(accent, try field(body, depth: next))
        case .radical(let degree, let body):
            let index = try degree.map { try row($0, depth: next) }
            return .radical(.squareRoot, index: index, body: try field(body, depth: next))
        case .delimited(let left, let body, let right):
            return try .delimited(delimiter(left), row(body, depth: next), delimiter(right))
        case .overline(let body):
            return .bar(try field(body, depth: next), above: true)
        case .underline(let body):
            return .bar(try field(body, depth: next), above: false)
        case .largeOperator(let value, let limits):
            guard let op = LargeMathOperator.named[try name(value)] else {
                throw BarenError("Unknown large math operator: " + value)
            }
            let placement: LimitPlacement
            switch limits {
            case nil: placement = value == "int" || value == "oint" ? .side : .automatic
            case .automatic: placement = .automatic
            case .side: placement = .side
            case .stacked: placement = .stacked
            }
            return .largeOperator(op, placement)
        }
    }

    private mutating func listNode(_ item: Item, depth: Int) throws -> MathItem {
        switch item {
        case .style(let style): return .style(style.mathStyle)
        case .choice(let display, let text, let script, let scriptscript):
            return .choice(try [display, text, script, scriptscript].map { try row($0, depth: depth) })
        case .space(let space):
            switch space {
            case .thin: return .space(.named(.thin))
            case .negativeThin: return .space(.named(.negativeThin))
            case .medium: return .space(.named(.medium))
            case .thick: return .space(.named(.thick))
            case .quad: return .space(.quad(1))
            case .doubleQuad: return .space(.quad(2))
            }
        default: throw BarenError("Expected a math list node")
        }
    }
}
