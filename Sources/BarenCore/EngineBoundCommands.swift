// A control sequence bound to a register, a font or a character has a
// meaning of its own, independent of its spelling. Only unresolved symbols
// and aliases continue through the primitive dispatcher.
extension EngineJob {
    func executeBoundCommand(_ meaning: TeXMeaning, for token: TeXToken) throws -> TeXSymbol? {
        let point = token.point
        switch meaning {
        case .tokenRegister(let index):
            let global = try takeRegisterScope(at: point)
            try assignTokenList(index, global: global)
        case .dimensionRegister(let index):
            let global = try takeRegisterScope(at: point)
            try setDimension(.numbered(index), scanDimension(), global: global)
        case .countRegister(let index):
            let global = try takeRegisterScope(at: point, invalidPrefix: "Expected a macro definition after long prefix")
            try assignCount(index, global: global)
        case .skipRegister(let index), .muSkipRegister(let index):
            let global = try takeRegisterScope(at: point)
            try scanOptionalEquals()
            let register: GlueRegister
            if case .muSkipRegister = meaning { register = .muNumbered(index) }
            else { register = .numbered(index) }
            try assignGlue(register, try readGlue(mu: register.isMu), global: global)
        case .textFont(let font):
            // The physical font's policy can reject this selection. Keep
            // the explicit prefix until the selector has returned.
            let global = try checkedScope(at: point, invalidPrefix: "Invalid prefix before a font selection")
            try selectPhysicalFont(font, global: global)
            assignmentPrefixes = []
        case .japaneseFont(let font):
            let global = try checkedScope(at: point, invalidPrefix: "Invalid prefix before a font selection")
            assignmentPrefixes = []
            state.selectJapaneseFont(font)
            if global { for i in saved.indices { saved[i].selectJapaneseFont(font) } }
        case .japaneseCharacterConstant(let code):
            guard assignmentPrefixes.isEmpty else { throw fail("Invalid prefix before a character") }
            try emitPTeXCode(code, at: point)
            return nil
        case .characterConstant(let code):
            guard assignmentPrefixes.isEmpty else { throw fail("Invalid prefix before a character") }
            try writeCharacterConstant(code, at: point)
            return nil
        case .mathCharacterConstant:
            throw fail("Math character outside a supported math list")
        case .alias(let original): return original
        case .noexpandRelax: return .control("relax")
        case .macro(let macro) where macro.usesKernelErrorHandler:
            // Resolve a saved copy without changing its calling site.
            return token.protected ? nil : .control("@latex@error")
        case .macro, .undefined: return token.protected ? nil : token.symbol
        }

        // Only an assignment that actually completed can insert this token.
        try finishAssignment()
        return nil
    }

    private func checkedScope(at source: SourcePoint, invalidPrefix: String) throws -> Bool {
        let global = assignmentIsGlobal(assignmentPrefixes.contains(.global))
        try checkRunningHeadGlobalAssignment(global, at: source)
        guard !assignmentPrefixes.hasMacroOnlyPrefix else { throw fail(invalidPrefix) }
        return global
    }

    private func takeRegisterScope(at source: SourcePoint,
                                   invalidPrefix: String = "Expected a macro definition after prefix") throws -> Bool {
        let global = try checkedScope(at: source, invalidPrefix: invalidPrefix)
        assignmentPrefixes = []
        return global
    }

    // Accept a scalar as a number without treating it as a slot in an
    // eight-bit font. Both \char and a bound \chardef take this path.
    func writeWideCharacter(_ code: Int, at source: SourcePoint) throws {
        guard let scalar = Unicode.Scalar(code) else { throw fail("Invalid character code", at: source) }
        guard state.font.isNull else {
            throw fail("Rendering a Unicode character outside the eight-bit font is unavailable", at: source)
        }
        try nullCharacter(scalar, at: source, space: false)
    }

    func writeCharacterNumber(_ code: Int, at source: SourcePoint) throws {
        if usesXeTokens, code > 255 { return try writeWideCharacter(code, at: source) }
        if try writeIconSlot(code, at: source) || writeTXTextSlot(code, at: source) || writeAMSTextSlot(code, at: source) ||
            writeNewTXMathSlot(code, at: source) { return }
        if try writeEulerTextSlot(code, at: source) { return }
        if try writeCorkSlot(code, at: source) { return }
        let unicode = engineProfile == .pTeX && code > 255 ? PTeXCharacters.convert(code, using: "toucs") : code
        guard let scalar = Unicode.Scalar(unicode) else { throw fail("Invalid or unmapped character code") }
        if engineProfile.isJapanese && code > 255 { try emitJapanese(scalar, at: source) }
        else if state.font.isNull && (0...255).contains(code) { try nullCharacter(scalar, at: source, space: false) }
        else if code == 32 { try writeLiteralSpace(at: source) }
        else if (33...126).contains(code) { try writeScalar(scalar, at: source) }
        else { throw fail("Rendering this eight-bit font slot is unavailable") }
    }

    func writeCharacterConstant(_ code: Int, at source: SourcePoint) throws {
        if usesXeTokens, code > 255 { return try writeWideCharacter(code, at: source) }
        if try writeIconSlot(code, at: source) || writeTXTextSlot(code, at: source) || writeAMSTextSlot(code, at: source) ||
            writeNewTXMathSlot(code, at: source) { return }
        if try writeEulerTextSlot(code, at: source) { return }
        if try writeCorkSlot(code, at: source) { return }
        if code == 32 { try writeLiteralSpace(at: source) }
        else { try write(String(Unicode.Scalar(code)!), at: source) }
    }
}

private extension TeXState {
    mutating func selectJapaneseFont(_ font: JapaneseFontSelection) {
        if font.vertical { japaneseVerticalFont = font }
        else { japaneseHorizontalFont = font }
    }
}
