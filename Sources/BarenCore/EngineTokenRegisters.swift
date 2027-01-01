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
        return try groupBody(storing: true)
    }

    // Private key outside TeX's numbered register range.
    static let everyEOFRegister = -1
    static let everyHBoxRegister = -2
    static let everyVBoxRegister = -3
    static let everyCRRegister = -4

    static let outputRegister = -5
    static let pdfPageResourcesRegister = -6

    // Some packages move an every-box token list to an ordinary register,
    // flanked by two expandable hooks. Check the live meanings without
    // expanding user code. Reject even a single nonempty token, an argument,
    // or a changed primitive: it could alter a box or affect a later page.
    func hasEmptyBoxHook(_ register: Int) -> Bool {
        guard let list = state.tokenLists[register], !list.isEmpty else { return true }
        guard list.count == 4, list.allSatisfy({ !$0.protected && !$0.frozenRelax && !$0.alignmentEnd }),
              case .control = list[2].symbol, list[1].symbol == .control("the"), isOriginalPrimitive(list[1]),
              case .tokenRegister(let id)? = getMeaning(list[2]), id >= 0,
              state.tokenLists[id]?.isEmpty != false else { return false }
        for i in [0, 3] {
            guard case .control = list[i].symbol, case .macro(let macro)? = getMeaning(list[i]),
                  !macro.isOuter, !macro.isProtected, macro.parameterMarkers.isEmpty,
                  macro.prefix.isEmpty, macro.delimiters.isEmpty,
                  macro.optionalFirst == nil, macro.documentArguments == nil,
                  macro.body.isEmpty else { return false }
        }
        return true
    }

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

    // XeTeX scans the UTF-16 string pool for a single newlinechar. A
    // supplementary scalar cannot match one unit, and splitting a surrogate
    // pair would produce input that the Unicode token reader cannot represent.
    func xePseudoSeparator(in text: String) throws -> Int {
        let code = state.newLineCharacter
        if (0xD800...0xDFFF).contains(code), text.utf16.contains(UInt16(code)) {
            throw fail("XeTeX newline character would split a surrogate pair")
        }
        return (0...0xFFFF).contains(code) ? code : -1
    }

    func scanPseudoInput(deferBranchAt depth: Int?) throws {
        let separator = state.newLineCharacter
        let byteSeparator = (0...255).contains(separator) ? separator : -1
        var text = ""
        var octets = Set<Int>()
        var offset = 0
        try spellTokens(generalText(deferBranchAt: depth)) { part, spelling in
            if usesXeTokens {
                text += part
                return
            }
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
        guard canPushInputFrame() else { throw fail("Input stack limit exceeded") }
        try chargeInput(text.utf8.count, for: .data)
        let lineBreak = usesXeTokens ? try xePseudoSeparator(in: text) : byteSeparator
        let reader = TeXReader(file: "<scantokens>", text: text, pseudoSeparator: lineBreak,
                               octets: octets, xeTokens: usesXeTokens)
        reader.inheritEndInput(from: inputContext.currentFile(in: frames)?.reader)
        frames.append(TeXFrame(reader, restoreAt: nil))
    }

    // An empty register is a valid source. Only nil means the operand
    // wasn't a register and may instead open a balanced token list.
    private func registerContents(_ token: TeXToken, deferBranchAt depth: Int? = nil) throws -> [TeXToken]? {
        let meaning = getMeaning(token)
        if case .tokenRegister(let index)? = meaning { return state.tokenLists[index] ?? [] }
        let name = primitiveName(token, meaning: meaning)
        if let index = namedTokenRegister(name) { return state.tokenLists[index] ?? [] }
        if name == "toks" {
            let index = try countIndex(deferBranchAt: depth)
            return state.tokenLists[index] ?? []
        }
        if name == "XeTeXinterchartoks", usesXeTokens {
            let pair = try xeClassPair(deferBranchAt: depth)
            return state.xeInterTokens[pair]
        }
        return nil
    }

    func storeTokenList(_ index: Int, _ tokens: [TeXToken], global: Bool) {
        if index == 12 { runningPagePacking?.recordValue("everypar", global: global) }
        state.tokenLists[index] = tokens
        if global { for i in saved.indices { saved[i].tokenLists[index] = tokens } }
    }

    // At an assignment value, the following two literal programs put an
    // opening brace ahead of one or two unexpanded register values:
    //   \expandafter{\the\A <tail>}
    //   \expandafter\expandafter\expandafter{\expandafter\the\expandafter\A\the\B <tail>}
    // The second expands B first, then A. Both are balanced general texts.
    // Keep the physical cursor at the tail and scan it normally.
    // Register assignment and copying preserve balanced general texts.
    // A prefix therefore has no outer brace to find and rescan. It cannot
    // contain an alignment terminator from an ordinary groupBody scan.
    func expandedRegisterPrefix() throws -> [TeXToken]? {
        guard nfssBodyAcquisition == nil, restrictedScanDepth == 0, state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              !isPackingRunningHead, !isPackingStandardOutputLayer,
              expansionDepth == 0, canPushInputFrame(reserving: 6),
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              frame.cursor <= frame.tokenCount - 5 else { return nil }
        let start = frame.cursor
        func plain(_ offset: Int) -> TeXToken? {
            let token = frame.token(at: start + offset)
            guard !token.protected, !token.frozenRelax, !token.alignmentEnd else { return nil }
            return token
        }
        func command(_ offset: Int, _ name: String) -> Bool {
            guard let token = plain(offset), token.symbol == .control(name) else { return false }
            return isOriginalPrimitive(token)
        }
        func contents(_ offset: Int) -> [TeXToken]? {
            guard let token = plain(offset), case .tokenRegister(let register)? = getMeaning(token),
                  register >= 0 else { return nil }
            return state.tokenLists[register] ?? []
        }
        guard command(0, "expandafter") else { return nil }
        let count: Int, left: [TeXToken], right: [TeXToken]
        if plain(1)?.symbol.category == 1 {
            guard command(2, "the"), let a = contents(3) else { return nil }
            count = 4
            left = a
            right = []
        } else {
            guard start <= frame.tokenCount - 11, command(1, "expandafter"), command(2, "expandafter"),
                  plain(3)?.symbol.category == 1, command(4, "expandafter"), command(5, "the"),
                  command(6, "expandafter"), let a = contents(7), command(8, "the"), let b = contents(9)
            else { return nil }
            count = 10
            left = a
            right = b
        }
        let size = left.count + right.count
        // Charge the copied register text, plus the backed-up operands of
        // every expandafter. Near a cancellation poll or the allocation limit retain the original scanner.
        let cost = size + (count == 4 ? 1 : 5)
        guard size <= Self.cancellationInterval, expansion.canAllocate(cost),
              count < execution.untilPoll else { return nil }
        try JobDeadline.check()
        try spend(count)
        try chargeExpansion(cost)
        frame.cursor += count
        point = right.last?.point ?? left.last?.point ?? frame.token(at: start + (count == 4 ? 1 : 3)).point
        return left + right
    }

    // A stored definition or token list may execute later. Reading
    // general text (e.g. for detokenize) only drops one-read flags.
    func captureGroupBody(startingWith prefix: [TeXToken] = []) throws -> [TeXToken] {
        let oldCapture = refs.captureScanDepth
        // groupBody enters a restricted scanner for the replacement.
        refs.captureScanDepth = restrictedScanDepth + 1
        defer { refs.captureScanDepth = oldCapture }
        return try groupBody(startingWith: prefix, storing: true)
    }

    func tokenListValue(wrapOutput: Bool) throws -> (TeXToken, [TeXToken]) {
        var token = try expandedOperand("token list or token register")
        while primitiveName(token) == "relax" { token = try expandedOperand("token list or token register") }
        let tokens: [TeXToken]
        if let source = try registerContents(token) {
            tokens = source
        } else {
            guard token.symbol.category == 1 || primitiveName(token) == "bgroup" else {
                throw fail("Expected opening brace or token register")
            }
            let body = try captureGroupBody()
            // TeX wraps a nonempty output routine scanned as general text.
            // Copying an existing token list does not introduce another group.
            if wrapOutput && !body.isEmpty {
                tokens = [TeXToken(symbol: .character("{", 1), point: token.point)]
                    + body + [TeXToken(symbol: .character("}", 2), point: point)]
            } else {
                tokens = body
            }
        }
        return (token, tokens)
    }

    func assignTokenList(_ index: Int, global: Bool) throws {
        try scanOptionalEquals()
        // A numeric \toks index may have pushed the equals sign back.
        // As in raw(), charge its return before looking at the value.
        try returnEmptyTokenFrames()
        if index >= 0, !global, let prefix = try expandedRegisterPrefix() {
            let result = try captureGroupBody(startingWith: prefix)
            storeTokenList(index, result, global: false)
            return
        }
        let (token, tokens) = try tokenListValue(wrapOutput: index == Self.outputRegister)
        if index == Self.pdfPageResourcesRegister {
            guard preamble, global || saved.isEmpty, pdfResources.install(try spellTokens(tokens)) else {
                throw fail("Unsupported PDF page resource list", at: token.point)
            }
        }
        if index == Self.outputRegister {
            let standard = try Self.formatOutputRoutine.get()
            // Event-only clients cannot execute a macro at a physical line cut.
            let numbered = try outputProduct == .document && LineNumberOutput.matches(tokens)
            let paired = outputProduct == .document && inTwoColumns && StripColumnOutput.matches(tokens)
            let customAt = numbered || paired || tokens.elementsEqual(standard, by: { $0.symbol == $1.symbol }) ? nil : token.point
            state.lineNumberOutputAt = numbered ? token.point : nil
            if global { for i in saved.indices { saved[i].lineNumberOutputAt = state.lineNumberOutputAt } }
            if customAt == nil { restoreUnboxedPageSpecials() }
            let resumed = customAt == nil && explicitOutput.hasPending ? try takeExplicitPageForLayout() : nil
            state.customOutputAt = customAt
            if global { for i in saved.indices { saved[i].customOutputAt = customAt } }
            if let resumed {
                try appendResumedExplicitPage(resumed, at: token.point)
            }
            if paired { emit(.outputParameter(.trackStripColumns, global: true)) }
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
            if fontProfile != .computerModern || engineProfile.isJapanese {
                _ = try physicalFont(font.name)
                return [TeXToken(symbol: .fontIdentifier(selected.name, font), point: p)]
            }
            return [try fontIdentifierToken(font, at: p)]
        }
        if primitiveName(operand) == "nullfont" || (primitiveName(operand) == "font" && state.font.isNull) {
            return [TeXToken(symbol: .fontIdentifier("nullfont", nil), point: p)]
        }
        if case .textFont(let font)? = getMeaning(operand) {
            return [try fontIdentifierToken(font, at: p)]
        }
        if primitiveName(operand) == "font", engineProfile.usesPDFTeXPrimitives {
            let selected = try selectedTextFont()
            return [try fontIdentifierToken(FontInstance(name: selected.name, size: selected.size), at: p)]
        }
        if let expression = try internalExpression(operand, deferBranchAt: depth) {
            return symbolList(formatGlue(expression, mu: expressionGlueUnit(operand) == true), p)
        }
        if let tokens = try registerContents(operand, deferBranchAt: depth) { return tokens }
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
