// Isolated running-head evaluation admits only classified effects. A newly
// implemented Swift adapter must not silently become available here merely
// because its persistent state lives outside TeXState or its save stack.
extension EngineJob {
    func checkRunningHeadGlobalAssignment(_ global: Bool, at source: SourcePoint) throws {
        if isPackingRunningHead && global {
            throw fail("A global assignment inside a running head is unsupported", at: source)
        }
    }

    // amsmath derives a zero-width strut for the active math size. Its
    // box register survives the output group. Check the entire operand
    // sequence, then run the original box commands in the normal scanner.
    // Do not grant global setbox permission to arbitrary page-style code.
    private func allowRunningMathStrut() throws -> Bool {
        guard engineProfile.isJapanese, let packing = runningPagePacking, packing.field != nil,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              (state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true),
              (state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true),
              case .characterConstant(11)? = getMeaning(controlToken("strutbox")),
              case .dimensionRegister(13)? = getMeaning(controlToken("normallineskiplimit")),
              ["hbox", "vbox", "lower", "kern", "copy"].allSatisfy({ isOriginalPrimitive(controlToken($0)) })
        else { return false }
        let index: Int
        switch getMeaning(controlToken("strutbox@")) {
        case .characterConstant(let register)?, .mathCharacterConstant(let register)?: index = register
        default: return false
        }
        guard index > 51, index <= state.counts[14, default: 0],
              index >= 256 || index < state.counts[20, default: 0] else { return false }
        let expected = try Self.standardOutputFontSymbols(
            #"\strutbox@\hbox{\lower.5\normallineskiplimit\vbox{\kern-\normallineskiplimit\copy\strutbox}}"#)
        var operands: [TeXToken] = []
        for symbol in expected {
            guard let token = try raw(), !token.protected, !token.frozenRelax,
                  token.symbol == symbol else { return false }
            operands.append(token)
        }
        try push(operands)
        packing.recordStrut(index)
        return true
    }

    func checkRunningHeadCommand(_ name: String, global: Bool, at source: SourcePoint) throws {
        if isPackingRunningPageMaterial {
            // Local physical definitions share a font identifier while the
            // selector itself is scoped to the field's box. The live job
            // retains those names in the order in which fields were packed.
            if global, name == "font", try permitsRunningFontDefinition(at: source) { return }
            if ["fontdimen", "hyphenchar", "skewchar", "jfont", "tfont"].contains(name)
                || global && (name == "nullfont" || name == "font") {
                throw fail("A persistent font assignment in live running material is unsupported", at: source)
            }
            if global && name == "setbox", try !allowRunningMathStrut() {
                throw fail("A global box assignment in live running material is unsupported", at: source)
            }
            if ["shipout", "baren@standardoutputpage", "output", "newpage", "baren@clearpage", "clearpage", "enddocument"].contains(name) {
                throw fail("Output reentry inside live running material is unsupported", at: source)
            }
            return
        }
        guard isPackingRunningHead else { return }
        // Inspect the resolved, executed command, not a public macro's name or
        // stored tokens. Skipped branches and stored definitions stay harmless.
        if Self.runningHeadAssignments.contains(name) || isIntegerParameter(name)
            && Self.runningHeadScopedIntegers.contains(name)
            || Self.glueParameterNames.contains(name) || Self.muParameters.contains(name)
            || state.dimensions[name] != nil {
            try checkRunningHeadGlobalAssignment(global, at: source)
            return
        }
        if Self.runningHeadLocalCommands.contains(name) || Self.runningHeadCheckedHooks.contains(name)
            || OT1TextAccent.commands[name] != nil || OT1TextAccent.symbols[name] != nil
            || EncodedTextSymbol.wrappers[name] != nil || EncodedTextSymbol.named[name] != nil
            || EncodedTextSymbol.composites.contains(name) {
            return
        }
        if ["write", "openout", "closeout"].contains(name) { try checkRunningHeadIO(at: source) }
        throw fail("An unclassified or persistent command inside a running head is unsupported: \\" + name, at: source)
    }

    // Box operands and internal vertical lists can dispatch without execute.
    // They use the same policy after ordinary expansion and alias resolution.
    func checkRunningHeadToken(_ token: TeXToken) throws {
        guard isPackingRunningHead || isPackingRunningPageMaterial,
              !token.frozenRelax, !actsAsRelaxAfterNoexpand(token),
              let name = primitiveName(token) else { return }
        let global = assignmentIsGlobal(assignmentPrefixes.contains(.global) || name == "gdef" || name == "xdef")
        try checkRunningHeadCommand(name, global: global, at: token.point)
    }

    func checkRunningHeadIO(at source: SourcePoint) throws {
        if isPackingRunningHead {
            throw fail("Stream I/O inside a running head is unsupported", at: source)
        }
    }

    private static let runningHeadAssignments: Set<String> = [
        "nullfont", "everyeof", "everyhbox", "everyvbox", "everycr", "output", "setbox", "wd", "ht", "dp",
        "fam", "jfam", "uccode", "lccode", "mathcode", "delcode", "parshape", "mathchardef",
        "endlinechar", "newlinechar", "chardef", "kchardef", "dimen", "dimendef",
        "count", "countdef", "advance", "multiply", "divide", "def", "edef", "gdef", "xdef", "let",
        "futurelet", "escapechar", "catcode", "makeatletter", "makeatother", "sfcode", "spacefactor",
        "setlength", "addtolength", "font", "jfont", "tfont", "kcatcode", "kansujichar", "kanjiskip", "xkanjiskip",
        "autoxspacing", "noautoxspacing", "xspcode", "inhibitxspcode", "autospacing", "noautospacing",
        "prebreakpenalty", "postbreakpenalty", "jcharwidowpenalty", "muskip", "muskipdef", "skip", "skipdef",
        "toks", "toksdef"
    ]

    private static let runningHeadScopedIntegers: Set<String> = Set([
        "globaldefs", "tracinglostchars", "delimiterfactor", "savingvdiscards", "holdinginserts",
        "outputpenalty", "maxdeadcycles"
    ]).union(EngineClock.keys.keys).union(PagePenalties.parameters.keys).union(ParagraphParameters.integers.keys)

    // These operations contribute material, manipulate only the current local
    // list, or select a local text face. Box-register consumption/copy, math
    // setup, references and format declarations are deliberately absent.
    private static let runningHeadLocalCommands: Set<String> = [
        "baren@textfont", "baren@maybeitalic", "baren@tocmkern", "leaders", "/", "lower", "raise",
        "vbox", "vtop", "hbox", "hrule", "vrule", "rule", "char", "kchar", "null", "smash",
        "hskip", "hfil", "hfill", "hfilneg", "hss", "kern", "unskip", "unkern", "unpenalty",
        "leavevmode", "baren@removeindent", "discretionary", "-", "prevdepth", "vskip", "vfil", "vfill", "vfilneg", "vss",
        "penalty", "vspace", "addpenalty", "baren@coalescevspace", "uppercase", "lowercase",
        "begingroup", "bgroup", "endgroup", "egroup", "aftergroup", "afterassignment",
        "global", "long", "protected", "outer", "relax", "ignorespaces",
        "par", EngineJob.formatParagraphName, "indent", "noindent",
        "immediate", " ", "%", "#", "$", "&", "_", "{", "}", "quad", "qquad",
        "normalfont", "rmfamily", "sffamily", "ttfamily", "bfseries", "mdseries", "itshape", "slshape", "scshape", "upshape",
        // The Japanese format's usefont selects the same local roman face
        // through romanencoding before its ordinary family/series/shape steps.
        "fontencoding", "romanencoding", "fontfamily", "fontseries", "fontshape", "selectfont", "baren@fontrequest",
        "baren@selectfontafterrequest", "baren@updatesize", "baren@declaredaccent",
        "href", "hyperlink", "hypertarget", "special"
    ]

    // Invocation resolves inherited code first. Empty calls are harmless;
    // running or consuming registered code is rejected by the hook methods.
    private static let runningHeadCheckedHooks: Set<String> = [
        "UseHook", "UseOneTimeHook", "UseHookWithArguments", "UseOneTimeHookWithArguments", "baren@usenexthook"
    ]
}
