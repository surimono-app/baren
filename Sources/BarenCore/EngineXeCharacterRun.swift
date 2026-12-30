// This is execution state, not a register. Commands that open or close
// a group end a run before changing the meaning of any spacing tokens.
struct XeCharacterRun {
    enum Origin { case literal, number, constant }
    static let boundary = 4095
    var previous = boundary
    var endsInIgnoredCharacter = false
    var lostCharacter = false
}

extension EngineJob {
    func assignLet(_ target: TeXSymbol, from source: TeXToken, global: Bool) {
        let meaning = meaningForLet(source)
        var slot = XeCharacterRun.Origin.literal
        if usesXeTokens, case .alias(.character(_, 12)) = meaning {
            slot = state.definitions.xeSlotAliases[source.symbol] ?? source.xeSlotOrigin
        }
        assign(target, meaning, global: global, xeSlot: slot)
    }

    var xeTextMode: Bool {
        !inMathMode && !inWriteExpansion && (inRestrictedHorizontalBox ||
            (verticalBoxLevels.last?.paragraph ?? document))
    }

    // Inspect only tokens about to execute. A control sequence expanding
    // to text can continue the current run. A command such as \char has
    // to scan its operand before the class is known.
    func processXeToken(_ token: TeXToken, meaning: TeXMeaning?) throws -> Bool {
        var origin = token.xeSlotOrigin
        if case .alias(.character(_, 12))? = meaning {
            origin = state.definitions.xeSlotAliases[token.symbol] ?? origin
        }
        let enabled = state.xeInterTokenState > 0 && xeTextMode
        guard enabled || origin != .literal else { return false }
        guard assignmentPrefixes.isEmpty else { return false }
        if token.frozenRelax { return enabled ? try finishXeRun(before: token) : false }
        let symbol: TeXSymbol
        switch meaning {
        case .characterConstant(let code)?:
            guard let scalar = Unicode.Scalar(code) else { throw fail("Invalid character code") }
            return try insertXeTokens(before: scalar, category: 12, at: token.point, origin: .constant)
        case .alias(let original)?: symbol = original
        default: symbol = token.symbol
        }
        if case .character(let scalar, let category) = symbol, category == 11 || category == 12 {
            if enabled, try insertXeTokens(before: scalar, category: category, at: token.point,
                                            origin: origin, replayed: frames.last?.xeReplayedCharacter == true) { return true }
            // A hook may have turned insertion off or changed the font.
            // Use the current font but retain the original slot semantics.
            switch origin {
            case .number: try writeCharacterNumber(Int(scalar.value), at: token.point)
            case .constant: try writeCharacterConstant(Int(scalar.value), at: token.point)
            case .literal: return false
            }
            return true
        }
        if primitiveName(token, meaning: meaning) == "char" { return false }
        return try finishXeRun(before: token)
    }

    func finishXeRun(before token: TeXToken) throws -> Bool {
        let run = xeRun
        xeRun = XeCharacterRun()
        guard run.previous != XeCharacterRun.boundary, !run.endsInIgnoredCharacter else { return false }
        let pair = XeClassPair(left: run.previous, right: XeCharacterRun.boundary)
        let tokens = state.xeInterTokens[pair]
        guard !tokens.isEmpty else { return false }
        textGroupBoundary()
        // A temporary \noexpand command is not part of the token
        // restored by back_input. A frozen conditional relax is.
        try push([token.storedToken])
        try pushExpansion(tokens)
        return true
    }

    func insertXeTokens(before scalar: Unicode.Scalar, category: Int, at source: SourcePoint,
                        origin: XeCharacterRun.Origin, replayed: Bool = false) throws -> Bool {
        // A missing TFM glyph returns to the command loop. A command
        // can still trigger the post hook, but a character starts afresh.
        if xeRun.lostCharacter { xeRun = XeCharacterRun() }
        let current = xeCharacterClass(scalar.value)
        // Ignored marks do not change the class carried to the next
        // character, but suppress a trailing end-of-run insertion.
        xeRun.endsInIgnoredCharacter = current == 4096
        if xeRun.endsInIgnoredCharacter { return false }
        let left = xeRun.previous
        if left != XeCharacterRun.boundary || !replayed {
            let tokens = state.xeInterTokens[XeClassPair(left: left, right: current)]
            if !tokens.isEmpty {
                // Even a macro expanding to nothing ends the previous
                // ligature/kern search. An empty register does not.
                textGroupBoundary()
                // XeTeX adjusts the factor before looking up the pair.
                // The pending character updates it again on replay, with
                // the then-current sfcode. A macro may consume it instead.
                let code = state.spaceFactorCodes[scalar.value]
                if code != 0 { emit(.setSpaceFactor(code, source, adjust: true)) }
                // Replay the resolved character, not the \char command
                // or its alias. Inserted macros may take it as an argument.
                xeRun = XeCharacterRun()
                var character = TeXToken(symbol: .character(scalar, category), point: source)
                character.xeSlotOrigin = origin
                try push([character])
                frames.last?.xeReplayedCharacter = true
                try pushExpansion(tokens)
                return true
            }
        }
        xeRun.previous = current
        return false
    }
}
