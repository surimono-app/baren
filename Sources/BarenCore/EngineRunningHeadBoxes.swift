// Some classes install an actual box program for the journal mark and folio.
// Keep its tokens until shipout: both the mark macros and page count can change
// between selecting a style and shipping it.
extension EngineJob {
    func selectClassRunningHead(once: Bool) throws -> Bool {
        let duplex = sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
        func body(_ name: String) throws -> [TeXToken]? {
            guard case let .macro(macro)? = getMeaning(controlToken(name)), macro.prefix.isEmpty,
                  macro.delimiters.isEmpty else { return nil }
            return try macro.body.tokens(in: self)
        }
        guard try body("@oddfoot")?.isEmpty == true, try !duplex || body("@evenfoot")?.isEmpty == true,
              let odd = try body("@oddhead"), validRunningHead(odd, even: false) else { return false }
        let even = duplex ? try body("@evenhead") : nil
        guard !duplex || even.map({ validRunningHead($0, even: true) }) == true else { return false }
        let reverse = even ?? []
        let id: Int
        if let found = classHeadPrograms.firstIndex(where: {
            $0.0.elementsEqual(odd, by: { $0.symbol == $1.symbol })
                && $0.1.elementsEqual(reverse, by: { $0.symbol == $1.symbol })
        }) {
            id = found
        } else {
            guard classHeadPrograms.count < 256 else { return false }
            id = classHeadPrograms.count
            classHeadPrograms.append((odd, reverse))
        }
        if !once { state.pageStyle = .headings; state.classHeadID = id }
        emit(.classRunningHead(id, once: once))
        return true
    }

    private func validRunningHead(_ tokens: [TeXToken], even: Bool) -> Bool {
        let symbols = tokens.map(\.symbol)
        // The stock headings templates are actual TeX box programs too.
        // In particular their marks may retain glue, kerns and protected font
        // commands; those tokens must run at shipout, in the header's font.
        let stock: [TeXSymbol] = even
            ? [.control("thepage"), .control("hfil"), .control("slshape"), .control("leftmark")]
            : [.character("{", 1), .control("slshape"), .control("rightmark"), .character("}", 2),
               .control("hfil"), .control("thepage")]
        if symbols == stock { return true }
        let emptyBox: [TeXSymbol] = [.control("hbox"), .character("{",1), .character("}",2)]
        let suffix: [TeXSymbol] = even
            ? [.control("thepage"), .control("hfil"), .control("leftmark")] + emptyBox
            : [.control("hfil"), .control("thepage")]
        guard symbols.count > suffix.count, symbols.suffix(suffix.count).elementsEqual(suffix) else { return false }
        if even { return symbols.dropLast(suffix.count).allSatisfy { $0.name != nil } }
        guard symbols.starts(with: emptyBox), symbols.count >= emptyBox.count + suffix.count + 1 else { return false }
        let fields = symbols.dropFirst(emptyBox.count).dropLast(suffix.count)
        return ["leftmark","rightmark"].contains(fields.last?.name ?? "") && fields.dropLast().allSatisfy { $0.name != nil }
    }

    func packClassRunningHead(id: Int, even: Bool, page: Int64, width: Int64, marks: TeXMarkSnapshot) throws -> BarenPage {
        let child = EngineJob(project: project, fontProfile: fontProfile, engineProfile: engineProfile)
        child.loader = loader
        child.inheritTeXState(from: self)
        child.isPackingRunningHead = true
        // Empty hooks remain no-ops. Preserve their declarations and pending
        // code so an effectful invocation is diagnosed instead of disappearing.
        child.namedHooks = namedHooks
        child.documentHooks = documentHooks
        child.hookRules = hookRules
        let normalSpaceFactors = child.controlToken("normalsfcodes")
        let hasNormalSpaceFactors = child.getMeaning(normalSpaceFactors) != nil
        if !hasNormalSpaceFactors {
            for scalar in [UInt32(33), 44, 46, 58, 59, 63] {
                child.state.spaceFactorCodes[scalar] = normalRunningFrenchSpacing ? 1000 : defaultSpaceFactorCode(scalar)
            }
        }
        // NFSS emits changes relative to its previous face. Seed the fresh
        // layout with the active face before evaluating the class declarations.
        child.emit(.fontFace(state.font.face))
        child.emit(.fontSelection(sizeSP: state.dimensions["fontsize", default: 655360],
                                  baselineSP: state.dimensions["baselineskip", default: 12 * 65536]))
        child.emit(.spaceFactorCodes(child.state.spaceFactorCodes))
        child.fontShapeSpecifications = fontShapeSpecifications
        child.latinFamilySetups = latinFamilySetups
        child.latinFamilySetupTokens = latinFamilySetupTokens
        child.latinFontAdjustments = latinFontAdjustments
        child.selectedLatinFonts = selectedLatinFonts
        child.declaredMathSizes = declaredMathSizes
        child.fontParameters = fontParameters
        for (instance, parameters) in fontParameters {
            for (number, value) in parameters {
                try child.spend()
                child.emit(.textFontParameter(instance.name, instance.size, number, value))
            }
        }

        child.document = true
        child.pageProfileActive = true
        child.io.shippingPage = page
        child.io.entry = io.entry
        child.activeOutputMarks = marks
        child.state.counts[0] = page
        // The output routine restores normal typesetting and sets protect to relax.
        child.state.definitions[.control("protect")] = .alias(.control("relax"))
        // The pinned kernel suppresses these document-side records while it
        // constructs both running fields, even when they survive mark capture.
        let gobble = child.getMeaning(child.controlToken("@gobble")) ?? .alias(.control("@gobble"))
        for name in ["label", "index", "glossary"] { child.state.definitions[.control(name)] = gobble }
        let tokens = even ? classHeadPrograms[id].1 : classHeadPrograms[id].0
        let start = tokens.first?.point ?? point
        var reset = [child.controlToken("normalfont")]
        if child.getMeaning(child.controlToken("normalsize")) != nil { reset.append(child.controlToken("normalsize")) }
        if hasNormalSpaceFactors { reset.append(normalSpaceFactors) }
        let group = TeXToken(symbol: .character("{",1), point: start)
        let end = TeXToken(symbol: .character("}",2), point: start)
        try child.push(child.symbolList("to \(width)sp", start) + [group] + reset + tokens + [end])
        let stored = try child.captureHorizontalBox(at: start)
        try spend(child.steps)
        guard child.afterAssignmentToken == nil else {
            throw fail("Pending afterassignment at the running-head boundary is unsupported")
        }
        guard let layout = child.pageProbe else { throw fail("Missing running head box") }
        guard stored.writes.isEmpty, child.io.pending.isEmpty else { throw fail("Stream I/O inside a running head is unsupported") }
        let packed = try layout.storedBoxPage(stored, role: "header")
        // Loading a physical font changes its global parameters, including
        // when the load occurs in a header. Commit only a completed child;
        // failed probes and independent compilation jobs keep their state.
        lastBoxPacking = child.lastBoxPacking
        fontHyphenCharacters = child.fontHyphenCharacters
        selectedLatinFonts = child.selectedLatinFonts
        fontIdentifiers = child.fontIdentifiers
        pdfLastMatch = child.pdfLastMatch
        knownNFSSPhysicalFonts.formUnion(child.knownNFSSPhysicalFonts)
        let active = try selectedTextFont()
        let instance = FontInstance(name: active.name, size: active.size)
        let allowed = (0...255).contains(fontHyphenCharacters[instance, default: 45])
        if emittedFontHyphenation[state.font.face, default: true] != allowed {
            emit(.fontHyphenation(state.font.face, allowed: allowed))
            emittedFontHyphenation[state.font.face] = allowed
        }
        return packed
    }

    func caseMathEnd(for token: TeXToken) -> TeXToken? {
        guard case .macro(let delimiters)? = getMeaning(controlToken("l_text_math_delims_tl")) else { return nil }
        let tokens = delimiters.body
        var index = 0
        while index + 1 < tokens.count {
            if sameMeaning(token, tokens[index]) { return tokens[index + 1] }
            index += 2
        }
        return nil
    }

    func excludesCaseArgument(_ token: TeXToken) -> Bool {
        let symbol = token.symbol
        for name in ["l_text_case_exclude_arg_tl", "l_text_math_arg_tl"] {
            guard case .macro(let list)? = getMeaning(controlToken(name)) else { continue }
            if list.body.contains(where: { $0.symbol == symbol }) { return true }
            if let name = symbol.name, name.last == " ",
               list.body.contains(where: { $0.symbol == .control(String(name.dropLast())) }) { return true }
        }
        return false
    }

    func preservesCaseCommand(_ token: TeXToken) -> Bool {
        guard let name = token.symbol.name else { return false }
        if name == "MakeUppercase" || name == "MakeLowercase" { return true }
        // Protected marks can contain the public robust wrapper or its
        // already protected internal command with a trailing space.
        let publicName = name.last == " " ? String(name.dropLast()) : name
        guard case let .macro(macro)? = getMeaning(controlToken(publicName)) else { return false }
        return macro.body.suffix(2).map(\.symbol) == [.control("protect"), .control(publicName + " ")]
    }

    // Case-change only text in a formatted mark, preserving control sequences,
    // logo boxes and an explicit inner case override.
    func casedHeadTokens(_ input: [TeXToken], uppercase: Bool) -> [TeXToken] {
        var result: [TeXToken] = []
        var overrides = [uppercase]
        var nextCase: Bool?
        var cursor = 0
        var excludedArgumentPending = false
        while cursor < input.count {
            let token = input[cursor]
            cursor += 1
            if let end = caseMathEnd(for: token) {
                result.append(token)
                var depth = 0
                while cursor < input.count {
                    let next = input[cursor]
                    cursor += 1
                    result.append(next)
                    if depth == 0 && sameMeaning(next, end) { break }
                    if next.symbol.category == 1 { depth += 1 }
                    if next.symbol.category == 2 { depth -= 1 }
                }
                continue
            }
            if excludedArgumentPending && token.symbol.category == 1 {
                result.append(token)
                var depth = 1
                while cursor < input.count && depth > 0 {
                    let next = input[cursor]
                    cursor += 1
                    result.append(next)
                    if next.symbol.category == 1 { depth += 1 }
                    if next.symbol.category == 2 { depth -= 1 }
                }
                excludedArgumentPending = false
                continue
            }
            if excludesCaseArgument(token) {
                result.append(token)
                excludedArgumentPending = true
            } else if token.symbol.name == "MakeUppercase" || token.symbol.name == "MakeLowercase" {
                nextCase = token.symbol.name == "MakeUppercase"
            } else if token.symbol.category == 1 {
                overrides.append(nextCase ?? overrides.last!)
                nextCase = nil
                result.append(token)
            } else if token.symbol.category == 2 {
                if overrides.count > 1 { overrides.removeLast() }
                result.append(token)
            } else if case let .character(letter, cat) = token.symbol, cat == 11 || cat == 12 {
                let transformed = (nextCase ?? overrides.last!) ? String(letter).uppercased() : String(letter).lowercased()
                nextCase = nil
                result += transformed.unicodeScalars.map { scalar in
                    var changed = token
                    changed.symbol = .character(scalar, cat)
                    return changed
                }
            } else {
                result.append(token)
            }
        }
        return result
    }
}
