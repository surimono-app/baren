enum MathStyle: String {
    case display = "displaystyle"
    case text = "textstyle"
    case script = "scriptstyle"
    case scriptscript = "scriptscriptstyle"

    func selectedBranch(_ branches: [[MathItem]]) -> [MathItem] {
        switch self {
        case .display: return branches[0]
        case .text: return branches[1]
        case .script: return branches[2]
        case .scriptscript: return branches[3]
        }
    }

    // A choice is spliced into the current list. Style changes in it
    // persist, unlike changes inside a subsidiary list.
    func after(_ item: MathItem) -> Self {
        switch item {
        case .style(let style): return style
        case .choice(let branches): return selectedBranch(branches).reduce(self) { $0.after($1) }
        default: return self
        }
    }

    var fractionChild: Self {
        switch self {
        case .display: return .text
        case .text: return .script
        case .script, .scriptscript: return .scriptscript
        }
    }
    var scriptChild: Self { self == .display || self == .text ? .script : .scriptscript }
}

enum FractionRule {
    case standard, none, explicit(Int64)
}

struct FractionLayout {
    var rule: FractionRule = .standard
    var left = MathDelimiterCode(0)
    var right = MathDelimiterCode(0)
}

enum NamedMathSpace {
    case thin, negativeThin, medium, thick

    init?(_ name: String) {
        switch name {
        case ",", "thinspace": self = .thin
        case "!", "negthinspace": self = .negativeThin
        case ":", "medspace": self = .medium
        case ";", "thickspace": self = .thick
        default: return nil
        }
    }

    var register: String {
        switch self {
        case .thin, .negativeThin: return "thinmuskip"
        case .medium: return "medmuskip"
        case .thick: return "thickmuskip"
        }
    }

    func read(_ glue: TeXGlue) -> TeXGlue {
        self == .negativeThin ? glue.negated : glue
    }
}

enum MathSpace {
    case fixed(Int64), mu(Int64), quad(Int64), glue(TeXGlue, mu: Bool), named(NamedMathSpace)
    case control
    case leader(MathLeader)
}

// A whatsit occupies a place in the math list but is not a noad. Keep
// the validated data out of the formula string. Only an index is inserted
// there, and only the selected mathchoice branch reaches the backend.
enum DeferredMathOperation: Equatable, Sendable {
    case destination(String)
    case stream(id: Int, savesPosition: Bool)
    case emptySpecial
    indirect case hyperref(DVIHyperrefSpecial)
    indirect case paper(DVIPaperSpecial)
    indirect case view(DocumentViewSpecial)
    indirect case color(DVIColorSpecial)

    func append(to box: inout MathBox) {
        var rule = MathRule(xSP: box.widthSP, ySP: 0, widthSP: 0, heightSP: 0)
        switch self {
        case .destination(let id): rule.rotationAnchorID = id
        case let .stream(id, savesPosition):
            rule.deferredIO = id
            rule.savesPosition = savesPosition
        case .emptySpecial: rule.dviEmptySpecial = .empty
        case .hyperref(let special): rule.dviHyperref = special
        case .paper(let paper): rule.dviPaper = paper
        case .view(let view): rule.documentView = view
        case .color(let special):
            // Colors follow the selected branch and the final paint
            // order. They are neither glyphs nor zero-size rules.
            box.paintOrder.append(special.paintStep)
            return
        }
        box.addRule(rule)
    }
}

indirect enum MathItem {
    case glyph(UInt8), symbol(MathSymbol), group([MathItem]), style(MathStyle)
    case choice([[MathItem]])
    case fraction([MathItem], [MathItem], FractionLayout)
    case scripts(MathItem, upper: MathItem?, lower: MathItem?)
    case bar(MathItem, above: Bool)
    case largeOperator(LargeMathOperator, LimitPlacement)
    case operatorNucleus(MathItem, LimitPlacement)
    case classed(MathAtomClass, MathItem)
    case smashed(MathItem)
    case packed(MathBox, centeredOnAxis: Bool)
    case array(MathArrayFormat, cells: MathArrayContents, extras: [Int64])
    case accent(MathAccent, MathItem)
    case radical(MathDelimiterCode, index: [MathItem]?, body: MathItem)
    case delimited(MathDelimiterCode, [MathItem], MathDelimiterCode)
    case rule(width: Int64, height: Int64, depth: Int64)
    case space(MathSpace), penalty(Int64), discretionary(DiscretionaryLists)
    case whatsit(DeferredMathOperation)

    func mathCharacter(includingScripts: Bool) -> (Int, UInt8)? {
        switch self {
        case .glyph(let byte): return MathSymbol.asciiSlot(byte)
        case .symbol(let symbol): return (symbol.family, symbol.slot)
        // TeX closes a math group into a single nucleus only for a
        // scriptless ordinary atom. A braced relation remains a list,
        // even when it contains just one character (e.g. in \stackrel).
        case .group(let items) where items.count == 1 && items[0].atomClass == .ordinary:
            return items[0].mathCharacter(includingScripts: false)
        case .scripts(let nucleus, _, _) where includingScripts: return nucleus.mathCharacter(includingScripts: false)
        default: return nil
        }
    }

    var allowsPrecedingMathPenalty: Bool {
        if case .penalty = self { return false }
        return atomClass != .relation
    }

    // A text digit can be selected at script size by amstext. Require
    // one unshifted hbox per alternative, verified before flattening.
    static func isScriptDigitChoice(_ list: [MathItem]) -> Bool {
        guard list.count == 2, case .style(.script) = list[0], case .group(let group) = list[1],
              group.count == 1, case .choice(let options) = group[0], options.count == 4 else { return false }
        return options.allSatisfy { option in
            guard option.count == 1, case .packed(_, centeredOnAxis: false) = option[0] else { return false }
            return true
        }
    }

    // An isolated script (e.g. a footnote mark) becomes a shifted
    // hbox. Do not infer its node structure by counting painted runs.
    var isLoneScriptGlyph: Bool {
        guard case .scripts(.group(let base), let upper, let lower) = self,
              base.isEmpty, (upper == nil) != (lower == nil), let script = upper ?? lower else { return false }
        if case .group(let items) = script, items.count == 1 { return items[0].singleGlyph }
        return script.singleGlyph
    }

    // TeX removes a surrounding ordinary atom when its only field is
    // an accent noad. Keep existing scripts for the duplicate checks.
    var ungroupedAccent: MathItem {
        let ordinary: MathItem
        if case .classed(.ordinary, let body) = self { ordinary = body }
        else { ordinary = self }
        guard case .group(let fields) = ordinary, fields.count == 1 else { return self }
        switch fields[0] {
        case .accent, .scripts(.accent, _, _): return fields[0]
        default: return self
        }
    }

    // The accent builder moves scripts into the nucleus before stacking
    // the accent only for a single math character.
    var accentAbsorbingScripts: (MathAccent, MathItem)? {
        guard case .accent(let accent, let body) = self, body.singleGlyph else { return nil }
        return (accent, body)
    }

    // A missing accent only exposes a character if its original
    // nucleus was a character field. Recursively recovering a sub-list
    // can reveal its margin glyphs but cannot change the field type.
    var exposesAccentNucleus: Bool {
        switch self {
        case .accent(_, let body): return body.singleGlyph
        case .classed(.ordinary, let body): return body.exposesAccentNucleus
        case .group(let items) where items.count == 1: return items[0].exposesAccentNucleus
        default: return false
        }
    }

    var singleGlyph: Bool {
        if case .glyph = self { return true }
        if case .symbol = self { return true }
        // An explicit ordinary noad can carry the same character field
        // as an implicit one when a group is reduced to its nucleus.
        if case .classed(.ordinary, let body) = self { return body.singleGlyph }
        if case .group(let children) = self, children.count == 1, children[0].atomClass == .ordinary {
            return children[0].singleGlyph
        }
        return false
    }

    var atomClass: MathAtomClass {
        switch self {
        case .symbol(let s): return s.kind
        case .glyph(42), .glyph(43), .glyph(45): return .binary
        case .glyph(58), .glyph(60), .glyph(61), .glyph(62): return .relation
        case .delimited: return .inner
        case .largeOperator, .operatorNucleus: return .operatorAtom
        case .classed(let kind, _): return kind
        case .glyph(40), .glyph(91): return .opening
        case .glyph(33), .glyph(41), .glyph(63), .glyph(93): return .closing
        case .glyph(44), .glyph(59): return .punctuation
        case .scripts(let base, _, _): return base.atomClass
        default: return .ordinary
        }
    }

}

enum MathAtomClass: Int { case ordinary, operatorAtom, binary, relation, opening, closing, punctuation, inner }

struct MathParser {
    static let atomClasses: [String: MathAtomClass] = ["mathord": .ordinary, "mathbin": .binary, "mathrel": .relation,
        "mathopen": .opening, "mathclose": .closing, "mathpunct": .punctuation, "mathinner": .inner]
    let bytes: [UInt8]
    var hasLiteralQuotes = false
    var capturedBoxes: [MathBox] = []
    var discretionaries: [DiscretionaryLists] = []
    var arrayFormats: [MathArrayFormat] = []
    var buildCells: ((MathArrayFormat, [[[MathItem]]]) throws -> MathArrayCells)?
    var arrayCache = MathArrayContents.Cache()
    var scannedGlues: [ScannedMathGlue] = []
    var extendedFamilies: [Int: Int] = [:]
    var deferredOperations: [DeferredMathOperation] = []
    private(set) var glueIndex = 0
    private(set) var arrayBoundary: String? = nil
    var index = 0

    func error(_ text: String) -> BarenError { BarenError("Math column \(index + 1): " + text) }
    private static func isLetter(_ c: UInt8) -> Bool { (65...90).contains(c) || (97...122).contains(c) }
    static func isLiteral(_ c: UInt8) -> Bool {
        isLetter(c) || (48...57).contains(c) ||
            [33, 34, 40, 41, 42, 43, 44, 45, 46, 47, 58, 59, 60, 61, 62, 63, 91, 93, 96, 124].contains(c)
    }
    mutating func next() -> UInt8? {
        while index < bytes.count && [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
        return index < bytes.count ? bytes[index] : nil
    }
    mutating func command() -> String {
        index += 1
        let start = index
        while index < bytes.count && Self.isLetter(bytes[index]) { index += 1 }
        if start == index, index < bytes.count { index += 1 }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    static let ignoreSpaces = "\\ignorespaces "

    // Only skip this command between list items or before a script/limits
    // marker. A field is scanned by atom(), where this is not a valid atom.
    private mutating func nextInList() -> UInt8? {
        while let c = next() {
            guard c == 92, bytes[index...].starts(with: Self.ignoreSpaces.utf8) else { return c }
            index += Self.ignoreSpaces.utf8.count
        }
        return nil
    }

    enum End { case end, brace, bracket, right, of, arrayCell }
    mutating func row(depth: Int, until stop: End) throws -> [MathItem] {
        guard depth <= 32 else { throw error("Math nesting exceeds 32 levels") }
        var list: [MathItem] = []
        var numerator: [MathItem]?
        var fractionLayout = FractionLayout()
        var closed = false
        while let c = nextInList() {
            try JobDeadline.check()
            if (c == 125 && stop == .brace) || (c == 93 && stop == .bracket) {
                index += 1
                closed = true
                break
            }
            if c == 92 {
                let start = index
                let name = command()
                if stop == .arrayCell && ["barencell","barenrow","barenend"].contains(name) {
                    arrayBoundary = name
                    closed = true
                    break
                }
                if (name == "right" && stop == .right) || (name == "of" && stop == .of) {
                    closed = true
                    break
                }
                if let fraction = try fractionOperator(name) {
                    guard numerator == nil else { throw error("Ambiguous fraction: add braces to nest fractions") }
                    numerator = list
                    list = []
                    fractionLayout = fraction
                    continue
                }
                if name == "barendisc" {
                    let id = try mathCode(maximum: 4095)
                    guard discretionaries.indices.contains(id) else { throw error("Unknown discretionary list") }
                    list.append(.discretionary(discretionaries[id]))
                    continue
                }
                if name == "barenio" {
                    let index = try mathCode(maximum: 65_535)
                    guard deferredOperations.indices.contains(index) else { throw error("Unknown deferred math operation") }
                    list.append(.whatsit(deferredOperations[index]))
                    continue
                }
                if name == "penalty" {
                    let negative = next() == 45
                    if negative || next() == 43 { index += 1 }
                    let value = try mathCode(maximum: 2_147_483_647)
                    list.append(.penalty(Int64(negative ? -value : value)))
                    continue
                }
                if let style = MathStyle(rawValue: name) {
                    list.append(.style(style))
                    continue
                }
                index = start
            }
            // A leading script attaches to an empty ordinary atom.
            var item: MathItem = (c == 94 || c == 95) ? .group([]) : try atom(depth: depth)
            // A kern or glue node cannot take a script. TeX appends an
            // empty ordinary noad for a following subscript or superscript.
            if case .space = item { list.append(item); continue }
            var upper: MathItem?, lower: MathItem?
            item = item.ungroupedAccent
            if case .scripts(let base, let sup, let sub) = item {
                item = base
                upper = sup
                lower = sub
            }
            while let marker = nextInList() {
                if marker == 92 {
                    let saved = index
                    if let placement = LimitPlacement(rawValue: command()) {
                        switch item {
                        case .largeOperator(let op, _): item = .largeOperator(op, placement)
                        case .operatorNucleus(let body, _): item = .operatorNucleus(body, placement)
                        default: throw error("A limits instruction requires a math operator")
                        }
                        continue
                    }
                    index = saved
                }
                guard marker == 94 || marker == 95 else { break }
                index += 1
                if marker == 94 {
                    guard upper == nil else { throw error("Duplicate superscript") }
                    upper = try atom(depth: depth + 1)
                } else {
                    guard lower == nil else { throw error("Duplicate subscript") }
                    lower = try atom(depth: depth + 1)
                }
            }
            if upper != nil || lower != nil { item = .scripts(item, upper: upper, lower: lower) }
            list.append(item)
        }
        if stop != .end && !closed { throw error("Missing math terminator: " + String(describing: stop)) }
        if let numerator { return [.fraction(numerator, list, fractionLayout)] }
        if stop == .end && list.isEmpty { throw error("Empty display formula") }
        return list
    }

    mutating func fractionOperator(_ name: String) throws -> FractionLayout? {
        let base = name.hasSuffix("withdelims") ? String(name.dropLast("withdelims".count)) : name
        guard ["over", "atop", "above"].contains(base) else { return nil }
        var result = FractionLayout()
        if name != base {
            result.left = try delimiter()
            result.right = try delimiter()
        }
        if base == "atop" { result.rule = .none }
        if base == "above" { result.rule = .explicit(try dimension()) }
        return result
    }

    mutating func consume(_ word: String) -> Bool {
        _ = next()
        guard bytes[index...].starts(with: word.utf8) else { return false }
        index += word.utf8.count
        return true
    }

    mutating func dimension(mathUnit: Bool = false) throws -> Int64 {
        _ = next()
        return try quantity(mathUnit: mathUnit, allowInfinite: false).amountSP
    }

    mutating func gluePart(mathUnit: Bool) throws -> TeXGluePart {
        _ = next()
        return try quantity(mathUnit: mathUnit, allowInfinite: true)
    }

    private mutating func quantity(mathUnit: Bool, allowInfinite: Bool) throws -> TeXGluePart {
        let start = index
        while index < bytes.count && ([43, 45, 46].contains(bytes[index]) || (48...57).contains(bytes[index])) { index += 1 }
        guard index > start, index + 2 <= bytes.count else { throw error("Expected a math dimension") }
        if allowInfinite, bytes[index...].starts(with: "fil".utf8) {
            let number = String(decoding: bytes[start..<index], as: UTF8.self)
            index += 3
            var order = 1
            while index < bytes.count, bytes[index] == 108 {
                guard order < 3 else { throw error("Glue order exceeds filll") }
                order += 1
                index += 1
            }
            guard let amount = texDimension(number + "pt") else { throw error("Invalid infinite math glue") }
            return TeXGluePart(amountSP: amount, order: order)
        }
        index += 2
        let unit = String(decoding: bytes[(index - 2)..<index], as: UTF8.self)
        if mathUnit && unit != "mu" { throw error("Expected mu after math kern") }
        let text = String(decoding: bytes[start..<(index - 2)], as: UTF8.self) + (mathUnit ? "pt" : unit)
        guard let value = texDimension(text) else {
            throw error("Invalid math dimension")
        }
        return TeXGluePart(amountSP: value)
    }

    mutating func mathCode(maximum: Int) throws -> Int {
        let hex = next() == 34
        if hex { index += 1 }
        let start = index
        while index < bytes.count && ((48...57).contains(bytes[index]) || (hex && (65...70).contains(bytes[index]))) { index += 1 }
        let digits = String(decoding: bytes[start..<index], as: UTF8.self)
        guard let value = Int(digits, radix: hex ? 16 : 10), value <= maximum else {
            throw error("Invalid numeric math code")
        }
        return value
    }

    mutating func delimiter() throws -> MathDelimiterCode {
        guard let token = next() else { throw error("Expected a delimiter after left or right") }
        let name: String
        if token == 92 {
            name = command()
            if name == "delimiter" { return MathDelimiterCode(try mathCode(maximum: 0x7FF_FFFF) & 0xFF_FFFF) }
            if name == "|" { return MathDelimiterCode(0x26B30D) }
        } else {
            name = String(decoding: [token], as: UTF8.self)
            index += 1
        }
        guard let value = MathDelimiterCode.named[name] else { throw error("Unknown math delimiter: " + name) }
        return MathDelimiterCode(value)
    }

    mutating func group(depth: Int) throws -> [MathItem] {
        guard next() == 123 else { throw error("Expected a braced fraction argument") }
        index += 1
        return try row(depth: depth + 1, until: .brace)
    }

    mutating func atom(depth: Int) throws -> MathItem {
        guard depth <= 32 else { throw error("Math nesting exceeds 32 levels") }
        guard let c = next() else { throw error("Expected a math atom") }
        let extended = extendedFamilies.isEmpty ? nil : extendedFamilies[index]
        if c == 123 { return .group(try group(depth: depth)) }
        if c == 92 {
            let name = command()
            if name == "ignorespaces" { throw error("Expected a math field before " + name) }
            if name == ScannedMathGlue.controlSymbol && glueIndex < scannedGlues.count {
                let space = scannedGlues[glueIndex]
                glueIndex += 1
                if let leader = space.leader { return .space(.leader(leader)) }
                return .space(.glue(space.value, mu: space.mu))
            }
            if name == "|" { return MathDelimiterCode.fixed(0x26B30D, kind: .ordinary) }
            if let item = MathDelimiterCode.fixed(named: name) { return item }
            if let symbol = MathSymbol.named[name] { return .symbol(symbol) }
            if let accent = MathAccent.named[name] {
                return .accent(accent, try atom(depth: depth + 1))
            }
            if let op = LargeMathOperator.named[name] {
                return .largeOperator(op, ["int", "oint"].contains(name) ? .side : .automatic)
            }
            if let space = NamedMathSpace(name) { return .space(.named(space)) }
            switch name {
            case " ": return .space(.control)
            case "barenarray":
                let start = arrayCache.completed
                let id = try mathCode(maximum: 1023)
                guard arrayFormats.indices.contains(id) else { throw error("Unknown math array format") }
                var rows: [[[MathItem]]] = [], cells: [[MathItem]] = [], extras: [Int64] = []
                while true {
                    let cell = try row(depth: depth + 1, until: .arrayCell)
                    if arrayBoundary == "barenend" && cell.isEmpty && cells.isEmpty && !rows.isEmpty { break }
                    cells.append(cell)
                    guard cells.count <= arrayFormats[id].columns.count else { throw error("Extra alignment tab in array") }
                    if arrayBoundary == "barencell" { continue }
                    rows.append(cells)
                    cells = []
                    guard rows.count <= 1024 else { throw error("Array exceeds 1024 rows") }
                    if arrayBoundary == "barenrow" { extras.append(try dimension()) }
                    else { extras.append(0); break }
                }
                guard let buildCells else { throw error("Missing array cell layout") }
                let format = arrayFormats[id]
                let contents = arrayCache.store(try buildCells(format, rows), rows: rows, since: start)
                return .array(format, cells: contents, extras: extras)
            case "barenbox", "barenvcenter":
                let id = try mathCode(maximum: 4095)
                guard capturedBoxes.indices.contains(id) else { throw error("Unknown box inside the math list") }
                return .packed(capturedBoxes[id], centeredOnAxis: name == "barenvcenter")
            case "mathop": return .operatorNucleus(try atom(depth: depth + 1), .automatic)
            case "smash": return .smashed(try atom(depth: depth + 1))
            case "mathord", "mathbin", "mathrel", "mathopen", "mathclose", "mathpunct", "mathinner":
                return .classed(Self.atomClasses[name]!, try atom(depth: depth + 1))
            case "quad", "qquad": return .space(.quad(name == "quad" ? 1 : 2))
            case "kern", "hskip", "mkern", "mskip":
                let mu = name == "mkern" || name == "mskip"
                let advance = try dimension(mathUnit: mu)
                if name == "hskip" || name == "mskip" {
                    let stretch = consume("plus") ? try gluePart(mathUnit: mu) : TeXGluePart()
                    let shrink = consume("minus") ? try gluePart(mathUnit: mu) : TeXGluePart()
                    return .space(.glue(TeXGlue(widthSP: advance, stretch: stretch, shrink: shrink), mu: mu))
                }
                return .space(mu ? .mu(advance) : .fixed(advance))
            case "delimiter":
                let code = try mathCode(maximum: 0x7FF_FFFF)
                let kind = MathAtomClass(rawValue: code >> 24) ?? .ordinary
                return MathDelimiterCode.fixed(code & 0xFF_FFFF, kind: kind)
            case "mathchar":
                let code = try mathCode(maximum: 32767)
                guard code >> 12 != 1 || (code >> 8 & 15) == 3 else {
                    throw error("A numeric large operator requires the extension font family")
                }
                if let extended, code >> 12 == 7 {
                    return .symbol(MathSymbol(code: code, text: "", family: extended))
                }
                return MathSymbol.decoded(code)
            case "mathaccent":
                let code = try mathCode(maximum: 32767)
                if let extended, code >> 12 == 7 {
                    return .accent(MathAccent(extended, UInt8(code & 255), ""), try atom(depth: depth + 1))
                }
                return .accent(MathAccent(code: code), try atom(depth: depth + 1))
            case "sqrt", "sqrtsign", "root", "radical":
                var sign = MathDelimiterCode.squareRoot
                var degree: [MathItem]?
                if name == "radical" { sign = MathDelimiterCode(try mathCode(maximum: 0xFF_FFFF)) }
                else if name == "root" { degree = try row(depth: depth + 1, until: .of) }
                else if name == "sqrt" && next() == 91 {
                    index += 1
                    degree = try row(depth: depth + 1, until: .bracket)
                }
                return .radical(sign, index: degree, body: try atom(depth: depth + 1))
            case "left":
                let left = try delimiter()
                let body = try row(depth: depth + 1, until: .right)
                return .delimited(left, body, try delimiter())
            case "vrule":
                var width: Int64 = 26214, height: Int64?, depth: Int64?
                while true {
                    if consume("width") { width = try dimension() }
                    else if consume("height") { height = try dimension() }
                    else if consume("depth") { depth = try dimension() }
                    else { break }
                }
                guard let height, let depth else { throw error("Math vrule requires explicit height and depth") }
                return .rule(width: width, height: height, depth: depth)
            case "mathchoice": return .choice(try (0..<4).map { _ in try group(depth: depth) })
            case "frac": return .fraction(try group(depth: depth), try group(depth: depth), FractionLayout())
            case "overline", "underline": return .bar(try atom(depth: depth + 1), above: name == "overline")
            default: throw error("Unsupported math command: " + name)
            }
        }
        // Literal double quotes and grave accents are ordinary family-zero
        // slots. Decode them like mathchar so the face supplies OT1 text
        // and a pair of grave accents can form the opening ligature.
        let quote = c == 34 || c == 96
        guard Self.isLiteral(c) else {
            throw error("Expected an ASCII letter, digit, operator, delimiter, or fraction")
        }
        index += 1
        if quote {
            hasLiteralQuotes = true
            return MathSymbol.decoded(Int(c))
        }
        if let extended, EngineJob.formatMathCode(Int(c)) >> 12 == 7 {
            return .symbol(MathSymbol(code: Int(c), text: "", family: extended))
        }
        return .glyph(c)
    }
}
