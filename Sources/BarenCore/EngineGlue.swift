import BarenParagraph

package struct DisplaySkips: Sendable, Equatable {
    package let above: TeXGlue?
    package let below: TeXGlue?
    package let aboveShort: TeXGlue?
    package let belowShort: TeXGlue?
    package init(above: TeXGlue? = nil, below: TeXGlue? = nil, aboveShort: TeXGlue? = nil, belowShort: TeXGlue? = nil) {
        self.above = above
        self.below = below
        self.aboveShort = aboveShort
        self.belowShort = belowShort
    }
}

enum GlueRegister: Hashable {
    case numbered(Int)
    case parameter(String)
    case muNumbered(Int)
    case muParameter(String)
    var floatSkipIndex: Int? {
        if case .numbered(let index) = self, (38...48).contains(index) { return index }
        return nil
    }

    var isMu: Bool {
        switch self { case .muNumbered, .muParameter: return true; default: return false }
    }
}

extension EngineJob {
    static let glueParametersInMath: Set<String> = [
        "tabskip", "abovedisplayskip", "belowdisplayskip", "abovedisplayshortskip", "belowdisplayshortskip"
    ]
    static let glueParameterNames: Set<String> = glueParametersInMath.union([
        "splittopskip", "rightskip", "leftskip", "parfillskip", "spaceskip", "xspaceskip",
        "topskip", "lineskip", "parskip", "baselineskip"
    ])
    static let muParameters: Set<String> = ["thinmuskip", "medmuskip", "thickmuskip"]
    var displaySkips: DisplaySkips {
        DisplaySkips(above: state.glues[.parameter("abovedisplayskip")],
                     below: state.glues[.parameter("belowdisplayskip")],
                     aboveShort: state.glues[.parameter("abovedisplayshortskip")],
                     belowShort: state.glues[.parameter("belowdisplayshortskip")])
    }

    func glueRegister(_ token: TeXToken, deferBranchAt depth: Int? = nil) throws -> GlueRegister? {
        if case .muSkipRegister(let index)? = getMeaning(token) { return .muNumbered(index) }
        if case .skipRegister(let index)? = getMeaning(token) { return .numbered(index) }
        guard let name = primitiveName(token) else { return nil }
        if name == "muskip" { return .muNumbered(try countIndex(deferBranchAt: depth)) }
        if Self.muParameters.contains(name) { return .muParameter(name) }
        if name == "skip" { return .numbered(try countIndex(deferBranchAt: depth)) }
        if Self.glueParameterNames.contains(name) || (engineProfile.isJapanese && (name == "kanjiskip" || name == "xkanjiskip")) { return .parameter(name) }
        return nil
    }

    func glue(_ register: GlueRegister) -> TeXGlue {
        if let glue = state.glues[register] { return glue }
        switch register {
        case .muParameter("thinmuskip"): return MathParameters.standard.thinMuGlue
        case .muParameter("medmuskip"): return MathParameters.standard.mediumMuGlue
        case .muParameter("thickmuskip"): return MathParameters.standard.thickMuGlue
        default: break
        }
        if case .parameter(let name) = register, let value = state.dimensions[name] { return TeXGlue(widthSP: value) }
        if register == .parameter("parfillskip") { return state.paragraph.lineSettings.lastLineFill }
        return TeXGlue()
    }

    func interlineGlue(after depth: Int64, before height: Int64) -> TeXGlue? {
        guard depth > InterlineGap.ignoredDepth else { return nil }
        let baseline = glue(.parameter("baselineskip"))
        let gap = InterlineGap(baseline: baseline.widthSP, previousDepth: depth, height: height,
                               limit: state.dimensions["lineskiplimit", default: 0])
        return gap.glue(baseline: baseline, lineSkip: glue(.parameter("lineskip")))
    }

    // Check scope while it is still known. A detached output layout
    // can consume local float skips and their restorations, but cannot
    // update the suspended builder's skip table on a global assignment.
    func assignGlue(_ register: GlueRegister, _ value: TeXGlue, global: Bool) throws {
        if global, isRunningNativeCustomOutput, register.floatSkipIndex != nil {
            throw fail("Outer layout material from a custom native output routine is unsupported")
        }
        storeGlue(register, value, global: global)
    }

    func storeGlue(_ register: GlueRegister, _ value: TeXGlue, global: Bool) {
        installGlue(register, value.forAssignment, global: global)
    }

    // TeX's get_preamble_token installs tabskip directly rather than
    // passing it through the ordinary assignment processor.
    func storePreambleTabSkip(_ value: TeXGlue) {
        installGlue(.parameter("tabskip"), value, global: assignmentIsGlobal(false))
    }

    private func installGlue(_ register: GlueRegister, _ value: TeXGlue, global: Bool) {
        runningPagePacking?.recordGlue(register, global: global)
        if document, let index = register.floatSkipIndex {
            if !global && !saved.isEmpty { localFloatGlue[saved.count, default: []].insert(index) }
            emit(.floatGlue(index, value))
        }
        if case .parameter(let name) = register, Self.layoutDefaults[name] != nil {
            state.dimensions[name] = value.widthSP
            if global { for i in saved.indices { saved[i].dimensions[name] = value.widthSP } }
            recordGeometryAssignment(name, global: global)
            emit(.verticalGlue(name,value))
        }
        if case .parameter(let name) = register {
            let key: WritableKeyPath<ParagraphParameters, TeXGlue>?
            switch name {
            case "leftskip": key = \.lineSettings.left
            case "rightskip": key = \.lineSettings.right
            case "parfillskip": key = \.lineSettings.lastLineFill
            case "spaceskip": key = \.space
            case "xspaceskip": key = \.sentenceSpace
            default: key = nil
            }
            if let key {
                state.paragraph[keyPath: key] = value
                state.paragraph.usesLineSettings = true
                if global {
                    for i in saved.indices {
                        saved[i].paragraph[keyPath: key] = value
                        saved[i].paragraph.usesLineSettings = true
                    }
                }
                emit(.paragraphParameters(state.paragraph))
            }
        }
        state.glues[register] = value
        if register == .parameter("kanjiskip") || register == .parameter("xkanjiskip") { synchronizeJapaneseParagraphSettings() }
        if global { for i in saved.indices { saved[i].glues[register] = value } }
    }

    func formatGlue(_ value: TeXGlue, mu: Bool = false) -> String {
        func unit(_ amount: Int64) -> String {
            let printed = printScaled(amount)
            return mu ? String(printed.dropLast(2)) + "mu" : printed
        }
        var text = unit(value.widthSP)
        for (keyword, part) in [(" plus ", value.stretch), (" minus ", value.shrink)] where part.amountSP != 0 {
            let number = printScaled(part.amountSP)
            text += keyword
            text += part.order == 0 ? unit(part.amountSP) : String(number.dropLast(2)) + "fi" + String(repeating: "l", count: part.order)
        }
        return text
    }

    // TeX's scan_keyword expands the input and puts partially matched letters
    // back when the keyword fails. A boundary such as '1ptplus1fil' is valid.
    func glueKeyword(_ keyword: String, skipSpaces: Bool = true) throws -> Bool {
        var read: [TeXToken] = []
        for letter in keyword {
            var next = try nextExpanded()
            while skipSpaces && read.isEmpty && next?.symbol.category == 10 { next = try nextExpanded() }
            if let next { read.append(next) }
            guard next?.symbol.literal?.lowercased() == String(letter) else {
                try putBackExpanded(read)
                return false
            }
        }
        return true
    }

    private func signedStart() throws -> (Int64, TeXToken) {
        var sign: Int64 = 1
        var token = try expandedOperand("glue or dimension")
        while token.symbol.otherCharacter == "+" || token.symbol.otherCharacter == "-" {
            if token.symbol.literal == "-" { sign = -sign }
            token = try expandedOperand("glue or dimension")
        }
        return (sign, token)
    }

    private func checkedDimension(_ number: Int64) throws -> Int64 {
        guard (-1_073_741_823...1_073_741_823).contains(number) else { throw fail("Dimension overflow") }
        return number
    }

    func internalUnit(_ coefficient: String, size: Int64) throws -> Int64 {
        let pieces = coefficient.split(maxSplits: 1, omittingEmptySubsequences: false) { $0 == "." || $0 == "," }
        guard let first = pieces.first, let whole = Int64(first.isEmpty ? "0" : String(first)),
              (-2_147_483_647...2_147_483_647).contains(whole) else { throw fail("Invalid dimension coefficient") }
        let fraction: Int64
        if pieces.count == 2 && !pieces[1].isEmpty {
            guard let f = texDimension("0." + pieces[1] + "pt") else { throw fail("Invalid dimension fraction") }
            fraction = f
        } else { fraction = 0 }
        let (integerPart, integerOverflow) = whole.multipliedReportingOverflow(by: size)
        let (fractionProduct, fractionOverflow) = (coefficient.first == "-" ? -fraction : fraction).multipliedReportingOverflow(by: size)
        guard !integerOverflow, !fractionOverflow else { throw fail("Dimension overflow") }
        let (result, sumOverflow) = integerPart.addingReportingOverflow(fractionProduct / 65_536)
        guard !sumOverflow else { throw fail("Dimension overflow") }
        return try checkedDimension(result)
    }

    // A noexpanded macro has already missed scan_dimen's internal-quantity
    // branch. Its second read is scan_int, so .5 is not an initial integer and
    // an internal dimension becomes a coefficient in sp requiring another unit.
    private func rescannedDimensionCoefficient(_ first: TeXToken) throws -> String {
        try putBackExpanded(first)
        let scanned = try scannedInteger()
        var coefficient = String(scanned.value)
        if let terminator = scanned.decimalTerminator,
           terminator.symbol.otherCharacter == "." || terminator.symbol.otherCharacter == "," {
            _ = try take("dimension decimal point")
            var fraction = ""
            while let next = try nextExpanded() {
                guard let text = next.symbol.otherCharacter, text.utf8.count == 1,
                      let byte = text.utf8.first, (48...57).contains(byte) else {
                    if next.symbol.category != 10 { try putBackExpanded(next) }
                    break
                }
                if fraction.utf8.count < 17 { fraction += text }
            }
            if !fraction.isEmpty { coefficient += "." + fraction }
        }
        return coefficient
    }

    private func scaledPart(first: TeXToken, sign: Int64, infinite: Bool, mu: Bool = false) throws -> TeXGluePart {
        var coefficient = ""
        if let expression = try internalExpression(first) {
            guard (expressionGlueUnit(first) == true) == mu else { throw fail("Incompatible glue units") }
            return TeXGluePart(amountSP: sign * expression.widthSP)
        }
        if let register = try glueRegister(first) {
            guard register.isMu == mu else { throw fail("Incompatible glue units") }
            return TeXGluePart(amountSP: sign * glue(register).widthSP)
        }
        if let register = try numericRegister(first) {
            if case .dimension = register {
                guard !mu else { throw fail("Incompatible glue units") }
                return try TeXGluePart(amountSP: sign * value(of: register))
            }
            coefficient = String(try value(of: register))
        } else if let integer = try internalInteger(first, deferBranchAt: nil) {
            coefficient = String(integer)
        } else if actsAsRelaxAfterNoexpand(first) {
            coefficient = try rescannedDimensionCoefficient(first)
        } else if ["'", "\"", "`"].contains(first.symbol.otherCharacter ?? "") {
            try putBackExpanded(first)
            coefficient = String(try integer())
        } else {
            var token: TeXToken? = first
            var whole: Int64 = 0
            var digits = 0
            var fraction = ""
            var sawDot = false
            while let text = token?.symbol.otherCharacter {
                if !sawDot && (text == "." || text == ",") { sawDot = true }
                else if let byte = text.utf8.first, (48...57).contains(byte), text.utf8.count == 1 {
                    digits += 1
                    if !sawDot {
                        whole = whole * 10 + Int64(byte - 48)
                        guard whole <= Int32.max else { throw fail("Integer outside supported range") }
                    } else if fraction.utf8.count < 17 { fraction += text }
                } else { break }
                token = try nextExpanded()
            }
            if let token { try putBackExpanded(token) }
            guard sawDot || digits > 0 else { throw fail("Expected a dimension coefficient") }
            coefficient = String(whole)
            if !fraction.isEmpty { coefficient += "." + fraction }
        }

        let unit = try expandedOperand("dimension unit")
        if let expression = try internalExpression(unit) {
            guard (expressionGlueUnit(unit) == true) == mu else { throw fail("Incompatible glue units") }
            return try TeXGluePart(amountSP: sign * internalUnit(coefficient, size: expression.widthSP))
        }
        if let register = try glueRegister(unit) {
            guard register.isMu == mu else { throw fail("Incompatible glue units") }
            return try TeXGluePart(amountSP: sign * internalUnit(coefficient, size: glue(register).widthSP))
        }
        if let register = try numericRegister(unit) {
            guard !mu else { throw fail("Incompatible glue units") }
            return try TeXGluePart(amountSP: sign * internalUnit(coefficient, size: value(of: register)))
        }
        if let size = try internalInteger(unit, deferBranchAt: dimensionBranchDepth) {
            guard !mu else { throw fail("Incompatible glue units") }
            return try TeXGluePart(amountSP: sign * internalUnit(coefficient, size: Int64(size)))
        }
        try putBackExpanded(unit)
        if try infinite && glueKeyword("fil") {
            var order = 1
            while try glueKeyword("l", skipSpaces: false) {
                order += 1
                guard order <= 3 else { throw fail("Glue order exceeds filll") }
            }
            guard let amount = texDimension(coefficient + "pt") else { throw fail("Invalid infinite glue coefficient") }
            try eatGlueUnitSpace()
            return TeXGluePart(amountSP: sign * amount, order: order)
        }
        if mu {
            guard try glueKeyword("mu"), let amount = texDimension(coefficient + "pt") else { throw fail("Expected a math unit (mu)") }
            try eatGlueUnitSpace()
            return TeXGluePart(amountSP: sign * amount)
        }
        let physicalTrue = try glueKeyword("true")
        let mag = physicalTrue ? try effectiveMagnification() : 1000
        let a = try expandedOperand("physical dimension unit")
        if engineProfile.isJapanese, let unit = a.symbol.literal, unit == "Q" || unit == "H" {
            guard let amount = texDimension(coefficient + unit, trueMagnification: mag, japaneseUnits: true) else {
                throw fail("Dimension overflow")
            }
            try eatGlueUnitSpace()
            return TeXGluePart(amountSP: sign * amount)
        }
        guard let firstLetter = a.symbol.literal, let secondLetter = try nextExpanded()?.symbol.literal else {
            throw fail("Expected a dimension unit")
        }
        let unitName = (firstLetter + secondLetter).lowercased()
        let amount: Int64
        if !physicalTrue, engineProfile.isJapanese, unitName == "zw" || unitName == "zh" {
            guard let font = state.japaneseHorizontalFont else { throw fail("A selected Japanese font is required for " + unitName) }
            let metrics = try font.metrics().dimensions(of: 0, at: font.sizeSP)
            let unit = unitName == "zw" ? metrics.widthSP : metrics.heightSP + metrics.depthSP
            amount = try internalUnit(coefficient, size: unit)
        } else if !physicalTrue && (unitName == "em" || unitName == "ex") {
            let size = state.dimensions["fontsize"]!
            let metrics = try selectedTextFont().metrics
            let scale = unitName == "em" ? metrics.quad(at: size) : metrics.xHeight(at: size)
            guard let scale else { throw fail("Font metric unit out of range") }
            amount = try internalUnit(coefficient, size: scale)
        } else {
            guard let physical = texDimension(coefficient + unitName, trueMagnification: mag) else {
                if ["sp","pt","in","pc","bp","cm","mm","dd","cc"].contains(unitName) { throw fail("Dimension overflow") }
                throw fail("Expected dimension and supported physical unit")
            }
            amount = physical
        }
        try eatGlueUnitSpace()
        return TeXGluePart(amountSP: sign * amount)
    }

    private func eatGlueUnitSpace() throws {
        if let t = try nextExpanded(), t.symbol.category != 10 { try putBackExpanded(t) }
    }

    func readDimension(mu: Bool = false) throws -> Int64 {
        let (sign, first) = try signedStart()
        return try scaledPart(first: first, sign: sign, infinite: false, mu: mu).amountSP
    }

    func readGlue(mu: Bool = false) throws -> TeXGlue {
        let (sign, first) = try signedStart()
        if let mathUnits = expressionGlueUnit(first), let expression = try internalExpression(first) {
            guard mathUnits == mu else { throw fail("Incompatible glue units") }
            return try scaledGlue(expression, factor: sign, divide: true)
        }
        if let register = try glueRegister(first) {
            guard register.isMu == mu else { throw fail("Incompatible glue units") }
            // Division by +1 or -1 preserves the full internal glue range.
            return try scaledGlue(glue(register), factor: sign, divide: true)
        }
        let width: Int64
        if actsAsRelaxAfterNoexpand(first) {
            // scan_glue backs a noninternal first token into scan_dimen. That
            // additional read precedes scan_dimen's own internal-value test.
            try putBackExpanded(first)
            width = try sign * readDimension(mu: mu)
        } else {
            width = try scaledPart(first: first, sign: sign, infinite: false, mu: mu).amountSP
        }
        func component(_ keyword: String) throws -> TeXGluePart {
            guard try glueKeyword(keyword) else { return TeXGluePart() }
            let (sign, token) = try signedStart()
            return try scaledPart(first: token, sign: sign, infinite: true, mu: mu)
        }
        return try TeXGlue(widthSP: width, stretch: component("plus"), shrink: component("minus"))
    }

    func addGlue(_ a: TeXGlue, _ b: TeXGlue) throws -> TeXGlue {
        guard let result = a.adding(b) else { throw fail("Glue arithmetic overflow") }
        return result
    }

    private func scaledGlue(_ glue: TeXGlue, factor: Int64, divide: Bool) throws -> TeXGlue {
        guard !divide || factor != 0 else { throw fail("Glue division by zero") }
        func scale(_ x: Int64) throws -> Int64 { divide ? x / factor : try checkedDimension(x * factor) }
        return try TeXGlue(widthSP: scale(glue.widthSP),
                           stretch: TeXGluePart(amountSP: scale(glue.stretch.amountSP), order: glue.stretch.order),
                           shrink: TeXGluePart(amountSP: scale(glue.shrink.amountSP), order: glue.shrink.order))
    }

    func glueArithmetic(_ command: String, register: GlueRegister, global: Bool) throws {
        try skipOptionalBy()
        let old = glue(register)
        let value: TeXGlue
        if command == "advance" { value = try addGlue(old, readGlue(mu: register.isMu)) }
        else { value = try scaledGlue(old, factor: Int64(integer()), divide: command == "divide") }
        try assignGlue(register, value, global: global)
    }

    // An argument to setlength is a closed token list. Scanning in isolation
    // keeps a missing unit from taking the first token of the next statement.
    func scanArgument<T>(_ tokens: [TeXToken], _ scan: () throws -> T) throws -> T {
        inputContext.suspend(&frames, at: point)
        defer { point = inputContext.resume(&frames) }
        try push(tokens)
        let result = try scan()
        while let trailing = try nextExpanded() {
            guard trailing.symbol.category == 10 || primitiveName(trailing) == "relax" else {
                throw fail("Unexpected trailing token in length argument " + trailing.symbol.notation)
            }
        }
        return result
    }
}

extension TeXGlue {
    // TeX's trap_zero_glue applies when a register is assigned, including
    // arithmetic results. Raw nodes and partially zero values retain their
    // orders, which e-TeX can inspect even for a zero coefficient.
    fileprivate var forAssignment: Self {
        guard widthSP == 0, stretch.amountSP == 0, shrink.amountSP == 0 else { return self }
        return Self()
    }

    /// Negating a skip reverses all three amounts, never the orders
    /// (even for a component whose current amount is zero).
    var negated: Self {
        Self(widthSP: -widthSP,
             stretch: .init(amountSP: -stretch.amountSP, order: stretch.order),
             shrink: .init(amountSP: -shrink.amountSP, order: shrink.order))
    }

    /// Both topskip and splittopskip lose the first box's height from
    /// their natural width. Even a zero-width skip keeps its flexibility.
    func adjustedForFirstBox(height: Int64) -> Self {
        Self(widthSP: max(0, widthSP - height), stretch: stretch, shrink: shrink)
    }

    func adding(_ other: Self) -> Self? {
        func sum(_ a: Int64, _ b: Int64) -> Int64? {
            let (value, overflow) = a.addingReportingOverflow(b)
            return !overflow && (-2_147_483_647...2_147_483_647).contains(value) ? value : nil
        }
        func combine(_ a: TeXGluePart, _ b: TeXGluePart) -> TeXGluePart? {
            if a.amountSP == 0 { return b }
            if b.amountSP == 0 { return a }
            if a.order != b.order { return a.order > b.order ? a : b }
            return sum(a.amountSP, b.amountSP).map { .init(amountSP: $0, order: a.order) }
        }
        guard let width = sum(widthSP, other.widthSP), let plus = combine(stretch, other.stretch),
              let minus = combine(shrink, other.shrink) else { return nil }
        return .init(widthSP: width, stretch: plus, shrink: minus)
    }
}
