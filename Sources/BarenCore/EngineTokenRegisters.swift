extension EngineJob {
    enum ExpandedListUse {
        case ordinary
        case macroReplacement
        case expandedText  // Return tokens to the input without quoting parameter markers for a macro definition.
        case caseConversion
        case diagnostic
    }

    // e-TeX scans a general text. An expandable token may supply the opening
    // brace; the material inside it is then read without expanding it.
    func generalText(deferBranchAt depth: Int? = nil) throws -> [TeXToken] {
        var opening = try expandedOperand("opening brace of general text", deferBranchAt: depth)
        while primitiveName(opening) == "relax" {
            opening = try expandedOperand("opening brace of general text", deferBranchAt: depth)
        }
        guard opening.symbol.category == 1 || primitiveName(opening) == "bgroup" else {
            throw fail("Expected opening brace of general text")
        }
        return try groupBody()
    }

    // Private key outside TeX's numbered register range.
    static let everyEOFRegister = -1
    static let everyHBoxRegister = -2
    static let everyVBoxRegister = -3
    static let everyCRRegister = -4

    static let outputRegister = -5
    static let pdfPageResourcesRegister = -6

    func namedTokenRegister(_ name: String?) -> Int? {
        switch name {
        case "everyeof": return Self.everyEOFRegister
        case "everyhbox": return Self.everyHBoxRegister
        case "everyvbox": return Self.everyVBoxRegister
        case "everycr": return Self.everyCRRegister
        case "output": return Self.outputRegister
        case "pdfpageresources" where engineProfile == .pdfTeX: return Self.pdfPageResourcesRegister
        default: return nil
        }
    }

    func scanPseudoInput(deferBranchAt depth: Int?) throws {
        let separator = state.newLineCharacter
        let byteSeparator = (0...255).contains(separator) ? separator : -1
        var text = ""
        var octets = Set<Int>()
        var offset = 0
        try spellTokens(generalText(deferBranchAt: depth)) { part, spelling in
            for c in part.unicodeScalars {
                // pdfTeX compares newlinechar with each byte, even inside
                // UTF-8 input. Keep unsplit Unicode text intact for rendering.
                if engineProfile.usesPDFTeXPrimitives, c.value >= 128 {
                    if spelling != .single, byteSeparator >= 128, c.utf8.contains(UInt8(byteSeparator)) {
                        for byte in c.utf8 {
                            octets.insert(offset)
                            text.unicodeScalars.append(Unicode.Scalar(byte))
                            offset += 1
                        }
                        continue
                    }
                }
                if c.value >= 128 && c.value < 256 && spelling == .single { octets.insert(offset) }
                text.unicodeScalars.append(c)
                offset += 1
            }
        }
        guard frames.count < 512 else { throw fail("Input stack limit exceeded") }
        sourceBytes += text.utf8.count
        guard sourceBytes <= ProjectInputs.jobLimit else { throw fail("Job input limit exceeded") }
        let reader = TeXReader(file: "<scantokens>", text: text, pseudoSeparator: byteSeparator, octets: octets)
        frames.append(TeXFrame(reader, restoreAt: nil))
    }

    func tokenRegister(_ token: TeXToken, deferBranchAt depth: Int? = nil) throws -> Int? {
        if case .tokenRegister(let index)? = getMeaning(token) { return index }
        if let index = namedTokenRegister(primitiveName(token)) { return index }
        if primitiveName(token) == "toks" { return try countIndex(deferBranchAt: depth) }
        return nil
    }

    func storeTokenList(_ index: Int, _ tokens: [TeXToken], global: Bool) {
        if index == 12 { recordRunningPageResetValue("everypar", global: global) }
        state.tokenLists[index] = tokens
        if global { for i in saved.indices { saved[i].tokenLists[index] = tokens } }
    }

    func assignTokenList(_ index: Int, global: Bool) throws {
        try scanOptionalEquals()
        var token = try expandedOperand("token list or token register")
        while primitiveName(token) == "relax" { token = try expandedOperand("token list or token register") }
        let tokens: [TeXToken]
        if let source = try tokenRegister(token) {
            tokens = state.tokenLists[source] ?? []
        } else {
            guard token.symbol.category == 1 || primitiveName(token) == "bgroup" else {
                throw fail("Expected opening brace or token register")
            }
            let body = try groupBody()
            // TeX wraps a nonempty output routine scanned as general text.
            // Copying an existing token list does not introduce another group.
            if index == Self.outputRegister && !body.isEmpty {
                tokens = [TeXToken(symbol: .character("{", 1), point: token.point)]
                    + body + [TeXToken(symbol: .character("}", 2), point: point)]
            } else {
                tokens = body
            }
        }
        if index == Self.pdfPageResourcesRegister {
            guard preamble, global || saved.isEmpty, pdfResources.install(try spellTokens(tokens)) else {
                throw fail("Unsupported PDF page resource list", at: token.point)
            }
        }
        if index == Self.outputRegister {
            let standard = try Self.formatOutputRoutine.get()
            let customAt = tokens.elementsEqual(standard, by: { $0.symbol == $1.symbol }) ? nil : token.point
            let resumed = customAt == nil && explicitOutput.hasPending ? try takeExplicitPageForStandardOutput() : nil
            state.customOutputAt = customAt
            if global { for i in saved.indices { saved[i].customOutputAt = customAt } }
            if let resumed {
                try appendResumedExplicitPage(resumed, at: token.point)
            }
            emit(.outputParameter(.customRoutine(customAt), global: global))
        }
        storeTokenList(index, tokens, global: global)
    }

    // scan_toks appends the result of an immediately encountered \the directly
    // to the token list under construction. Expansion in ordinary execution
    // instead puts those tokens back on the input stack for further expansion.
    func theTokens(at p: SourcePoint, deferBranchAt depth: Int? = nil) throws -> [TeXToken] {
        let operand = try expandedOperand("register after the", deferBranchAt: depth)
        if case .fontIdentifier = operand.symbol { return [TeXToken(symbol: operand.symbol, point: p)] }
        if let name = primitiveName(operand), ["textfont", "scriptfont", "scriptscriptfont"].contains(name) {
            guard let selected = try mathFamilySelection(name, depth: depth) else {
                return [TeXToken(symbol: .fontIdentifier("nullfont", nil), point: p)]
            }
            let font = FontInstance(name: selected.font.name, size: selected.font.size)
            _ = try physicalFont(font.name)
            return [TeXToken(symbol: .fontIdentifier(selected.name, font), point: p)]
        }
        if primitiveName(operand) == "nullfont" || (primitiveName(operand) == "font" && state.font.isNull) {
            return [TeXToken(symbol: .fontIdentifier("nullfont", nil), point: p)]
        }
        if let expression = try internalExpression(operand, deferBranchAt: depth) {
            return symbolList(formatGlue(expression, mu: expressionGlueUnit(operand) == true), p)
        }
        if let index = try tokenRegister(operand, deferBranchAt: depth) { return state.tokenLists[index] ?? [] }
        if let n = try internalInteger(operand, deferBranchAt: depth) { return symbolList(String(n), p) }
        if let register = try glueRegister(operand, deferBranchAt: depth) {
            return symbolList(formatGlue(glue(register), mu: register.isMu), p)
        }
        guard let register = try numericRegister(operand, deferBranchAt: depth) else {
            throw fail("Expected an internal integer, dimension, glue or token register")
        }
        let number = try value(of: register)
        switch register {
        case .count, .parameter, .magnification: return symbolList(String(number), p)
        case .dimension: return symbolList(printScaled(number), p)
        }
    }
}
