extension EngineJob {
    // These stock heads and decimal folios cannot observe temporary font
    // baseline, strut or independently allocated counter assignments. Check
    // the live commands as well as the style captured for this physical page.
    func canOmitStandardOutputFontAssignments() throws -> Bool {
        guard let style = standardOutputPageContext?.transition.standardFontLocalHookStyle,
              state.globalDefinitions == 0, !globalNext, !longNext, !protectedNext, !outerNext,
              afterAssignmentToken == nil, state.dimensions["z@"] == 0,
              (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true),
              (state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true),
              try hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor"),
              try hasKernelMeaning(controlToken("ps@plain"), named: "ps@plain"),
              try hasKernelMeaning(controlToken("ps@empty"), named: "ps@empty"),
              ["color@hbox", "color@endbox", "@begindvi", "@thehead", "@thefoot",
               "@themargin", "if@specialpage", "@specialstyle", "moveright"].allSatisfy({ getMeaning(controlToken($0)) == nil }),
              ["advance", "relax", "let", "global", "hbox", "vbox", "vfil", "hfil", "vskip",
               "box", "unvbox", "setbox", "dp", "aftergroup", "the", "ifodd",
               "iftrue", "iffalse", "baselineskip", "lineskip", "lineskiplimit", "sfcode"].allSatisfy({
                  isOriginalPrimitive(controlToken($0))
              }),
              sameMeaning(controlToken("if@twoside"), controlToken("iftrue"))
                || sameMeaning(controlToken("if@twoside"), controlToken("iffalse")) else { return false }
        for name in ["hb@xt@", "@tempboxa", "@outputbox", "endgraf", "@@par", "color@endgroup", "color@begingroup", "@endpefalse", "@typeset@protect", "z@skip", "z@"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else { return false }
        }
        for name in ["topmargin", "oddsidemargin", "evensidemargin", "headheight", "headsep", "textwidth", "footskip"] {
            let token = controlToken(name)
            if case .dimensionRegister? = getMeaning(token) { continue }
            guard getMeaning(token) == nil, state.dimensions[name] != nil else { return false }
        }

        return hasStandardOutputStockRunningMaterial(style)
    }

    // A live paragraph reset cannot affect the already-packed running text
    // when it leaves these stock, callback-free heads and folios unchanged.
    func hasStandardOutputStockRunningMaterial(_ style: PageStyle) -> Bool {
        guard matchesOutputField("@oddhead", []), matchesOutputField("@evenhead", []) else { return false }
        if style == .empty {
            guard matchesOutputField("@oddfoot", []), matchesOutputField("@evenfoot", []) else { return false }
        } else {
            let foot: [TeXSymbol] = [.control("reset@font"), .control("hfil"), .control("thepage"), .control("hfil")]
            guard matchesOutputField("@oddfoot", foot), matchesOutputField("@evenfoot", foot),
                  hasStandardOutputDecimalFolio() else { return false }
        }
        return true
    }

    func hasStandardOutputDecimalFolio() -> Bool {
        let decimal: [TeXSymbol] = [.control("arabic"), .character("{", 1)]
            + "page".unicodeScalars.map { .character($0, 11) } + [.character("}", 2)]
        let nativeDecimal: [TeXSymbol] = [.control("arabic"), .character("{", 1)]
            + "page".unicodeScalars.map { .character($0, 12) } + [.character("}", 2)]
        guard matchesOutputField("thepage", decimal) || matchesOutputField("thepage", nativeDecimal)
                || matchesOutputField("thepage", [.control("the"), .control("c@page")]),
              isDefined(.control("arabic")),
              sameMeaning(getMeaning(controlToken("arabic")), nil,
                          leftSymbol: .control("arabic"), rightSymbol: .control("arabic")),
              case .countRegister(0)? = getMeaning(controlToken("c@page")) else { return false }
        return true
    }

    private func matchesOutputField(_ name: String, _ symbols: [TeXSymbol]) -> Bool {
        guard case .macro(let macro)? = getMeaning(controlToken(name)),
              macro.prefix.isEmpty, macro.delimiters.isEmpty, macro.optionalFirst == nil,
              macro.documentArguments == nil, !macro.isLong, !macro.isOuter, !macro.isProtected,
              macro.body.count == symbols.count else { return false }
        return zip(macro.body, symbols).allSatisfy {
            $0.symbol == $1 && !$0.protected && !$0.frozenRelax
        }
    }

    // The original output vbox discards these local counter changes before
    // shipout hooks and delayed writes run. Observable work, next-use code,
    // warnings and possible overflow remain boundaries. This is not a
    // general interpreter for font hooks.
    func canOmitLocalNormalFontHook(_ registered: DocumentHook) throws -> Bool {
        guard registered.nextContributions.isEmpty, registered.declaredReversed != true,
              registered.argumentCount == nil || registered.argumentCount == 0,
              !hookRegistry.ordering.hasLocalRules(for: "normalfont"), !hookRegistry.ordering.hasDefaultRules,
              try canOmitStandardOutputFontAssignments() else { return false }

        // Predefined scratch and state registers may be used by the font
        // protocol itself. Only independently allocated counters are inert.
        let reserved = try Self.kernelCountRegisters.get()
        let contributions = registered.contributions(labels: registered.names, reversed: false)
        var tokenCount = 0
        for contribution in contributions {
            guard !contribution.usesArguments, contribution.tokens.count <= 250_000 - tokenCount else { return false }
            tokenCount += contribution.tokens.count
        }
        try spend(2 * tokenCount + 64)
        let tokens = contributions.flatMap(\.tokens)
        guard tokens.allSatisfy({ !$0.protected && !$0.frozenRelax }) else { return false }
        var cursor = 0
        var magnitudes: [Int: Int64] = [:]
        func spaces() {
            while cursor < tokens.count && tokens[cursor].symbol.category == 10 { cursor += 1 }
        }
        while cursor < tokens.count {
            spaces()
            if cursor == tokens.count { break }
            if tokens[cursor].symbol == .control("relax") { cursor += 1; continue }
            guard tokens[cursor].symbol == .control("advance") else { return false }
            cursor += 1; spaces()
            guard cursor < tokens.count, case .countRegister(let index)? = getMeaning(tokens[cursor]),
                  !reserved.contains(index) else { return false }
            cursor += 1; spaces()
            var number = ""
            if cursor < tokens.count, let literal = tokens[cursor].symbol.literal,
               (literal == "+" || literal == "-"), tokens[cursor].symbol.category == 12 {
                number += literal; cursor += 1
            }
            let digitStart = cursor
            while cursor < tokens.count, case .character(let scalar, 12) = tokens[cursor].symbol,
                  (48...57).contains(scalar.value) {
                number.unicodeScalars.append(scalar); cursor += 1
            }
            guard cursor > digitStart, let value = Int64(number), (-2_147_483_647...2_147_483_647).contains(value) else { return false }
            let accumulated = magnitudes[index, default: 0].addingReportingOverflow(abs(value))
            guard !accumulated.overflow, accumulated.partialValue <= 1_073_741_823 else { return false }
            magnitudes[index] = accumulated.partialValue
        }
        for (index, magnitude) in magnitudes {
            let value = state.counts[index, default: 0]
            guard (-2_147_483_647...2_147_483_647).contains(value),
                  abs(value) <= 2_147_483_647 - 2 * magnitude else { return false }
        }
        return true
    }
}
