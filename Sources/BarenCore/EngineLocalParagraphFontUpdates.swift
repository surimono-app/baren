// Structural checks for local paragraph updates in a selectfont hook.
// The relative-update patterns adapt KOMA-Script 3.43 (LPPL).
// See Notices/LaTeX-command-format.md.
// The packed fields and the page reset must see the same local program,
// even when a wrapper redefines a control without changing its name.
struct RunningParagraphProgram: Equatable, Sendable {
    struct Definition: Equatable, Sendable {
        let body: [TeXSymbol]
        let isLong: Bool
        let isProtected: Bool
    }
    let name: String
    let definition: Definition
    let relativeInputs: [Definition?]
}

extension EngineJob {
    // Tokenize the protocol once, independently of the input's category
    // codes. It is the actual document program that runs at page output.
    private static let relativeParagraphPrograms: Result<TeXDefinitions, Error> = Result {
        let parser = EngineJob(project: try ProjectInputs(files: [:]))
        parser.state.categories["@"] = 11
        let dimensions = ["parindent", "parskip", "parfillskip"]
        var body = #"\def\par@updaterelative{\begingroup"#
        for name in dimensions {
            body += #"\edef\reserved@a{\the\"# + name + #"}\ifx\reserved@a\f@"# + name
                + #"\aftergroup\"# + name + #"@update\fi"#
        }
        body += #"\endgroup}"#
        for name in dimensions {
            body += #"""
            \def\NAME@update{\scr@defaultunits\NAME\scr@NAME
              \begingroup\let\reserved@b\endgroup
              \edef\reserved@a{\the\NAME}\ifx\reserved@a\f@NAME\else
                \def\reserved@b{\endgroup\edef\f@NAME{\the\NAME}}%
              \fi\reserved@b}
            """#.split(separator: "NAME", omittingEmptySubsequences: false).joined(separator: name)
        }
        body += #"""
        \def\scr@defaultunits#1#2{\begingroup
          \edef\@tempa{#2}\expandafter\scr@@defaultunits\expandafter#1\@tempa plusplus\@nnil
          \edef\@tempa{\noexpand\endgroup\noexpand#1\the\glueexpr #1\relax}\@tempa}
        \def\scr@@defaultunits#1#2plus#3plus#4\@nnil{%
          \ifx\relax#3\relax\scr@@@defaultunits#1{}#2minusminus\@nnil
          \else\scr@@@defaultunits#1{#2}#3minusminus\@nnil\fi}
        \def\scr@@@defaultunits#1#2#3minus#4minus#5\@nnil{%
          \ifx\relax#2\relax
            \@defaultunits\@tempskipa#3pt\relax\@nnil #1\@tempskipa
          \else
            \@defaultunits\@tempskipa\z@\@plus#3pt\relax\@nnil #1\@tempskipa
            \@defaultunits\@tempskipa#2pt\relax\@nnil\advance#1\@tempskipa
          \fi
          \ifx\relax#4\relax\else
            \@defaultunits\@tempskipa\z@\@minus #4pt\relax\@nnil\advance#1\@tempskipa
          \fi}
        """#
        parser.frames.append(TeXFrame(TeXReader(file: "<relative paragraph settings>", text: body), restoreAt: nil))
        while let token = try parser.raw() {
            if try !parser.expandOne(token) { try parser.execute(token) }
        }
        return parser.state.definitions
    }

    private func hasLocalRelativeParagraphUpdate() throws -> Bool {
        let programs = try Self.relativeParagraphPrograms.get()
        for name in ["par@updaterelative", "parindent@update", "parskip@update", "parfillskip@update",
                     "scr@defaultunits", "scr@@defaultunits", "scr@@@defaultunits"] {
            let token = controlToken(name)
            guard let expected = programs[token.symbol],
                  sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol) else {
                return false
            }
        }
        for name in ["@defaultunits", "@tempskipa", "@nnil", "remove@to@nnil", "z@", "@plus", "@minus"] {
            guard try hasKernelMeaning(controlToken(name), named: name) else { return false }
        }
        for name in ["def", "edef", "ifx", "else", "aftergroup", "afterassignment", "the", "advance",
                     "glueexpr", "expandafter", "noexpand", "parindent", "parskip", "parfillskip"] {
            guard isOriginalPrimitive(controlToken(name)) else { return false }
        }
        // No active character or expandable helper can enter the unit
        // parser. The previous values are compared by meaning, not expanded.
        for name in ["scr@parindent", "scr@parskip", "scr@parfillskip"] {
            guard let spec = standardOutputMacroSymbols(getMeaning(controlToken(name))),
                  !spec.isEmpty, spec.allSatisfy({ symbol in
                      switch symbol {
                      case .control(let op): return ["z@", "@plus", "@minus"].contains(op)
                      case .character(_, let cat): return [10, 11, 12].contains(cat)
                      default: return false
                      }
                  }) else { return false }
        }
        return true
    }

    // Accept a single hook which locally disables itself before setting
    // paragraph lengths. The live running fields execute this code inside
    // their own groups. Page output rechecks the same target after packing.
    func localParagraphProgram(_ hook: DocumentHook) throws -> String? {
        guard !isPackingRunningHead, !engineProfile.isJapanese,
              fontProfile == .computerModern, standardOutputRelax("@typeset@protect"),
              state.globalDefinitions == 0, !globalNext, !longNext, !protectedNext, !outerNext,
              afterAssignmentToken == nil, hookRegistry["normalfont"]?.hasContributions != true,
              hook.nextContributions.isEmpty, hook.declaredReversed != true,
              hook.argumentCount == 0, isOriginalPrimitive(controlToken("begingroup")),
              isOriginalPrimitive(controlToken("endgroup")), isOriginalPrimitive(controlToken("let")),
              isOriginalPrimitive(controlToken("fi")), isOriginalPrimitive(controlToken("iftrue")),
              isOriginalPrimitive(controlToken("relax")),
              try hasKernelMeaning(controlToken("normalcolor"), named: "normalcolor") else { return nil }
        let actions = hook.contributions(labels: hook.names, reversed: false).filter { !$0.tokens.isEmpty }
        guard actions.count == 1, !actions[0].usesArguments, actions[0].tokens.count == 1,
              let token = actions[0].tokens.first, !token.protected, !token.frozenRelax, !token.alignmentEnd,
              let name = token.symbol.name, let body = standardOutputMacroSymbols(getMeaning(token)), body.count > 5,
              let condition = body[0].name, sameMeaning(controlToken(condition), controlToken("iftrue")),
              body[1] == .control("let"), body[2] == .control(name),
              let idle = body[3].name, standardOutputRelax(idle), body[4] == .control("fi") else { return nil }
        if body.dropFirst(5).elementsEqual([.control("par@updaterelative")]) {
            guard try hasLocalRelativeParagraphUpdate() else { return nil }
        } else {
            // Also support a direct local assignment of literal lengths.
            guard body.last == .control("relax"), let first = body[5].name,
                  ["parindent", "parskip", "parfillskip"].contains(first) else { return nil }
            for symbol in body.dropFirst(5) {
                switch symbol {
                case .character(_, let cat) where [10, 11, 12].contains(cat): continue
                case .control(let op) where ["parindent", "parskip", "parfillskip", "relax"].contains(op)
                    && isOriginalPrimitive(controlToken(op)): continue
                default: return nil
                }
            }
        }
        return name
    }

    func runningParagraphProgram(_ hook: DocumentHook) throws -> RunningParagraphProgram? {
        func definition(_ name: String) -> RunningParagraphProgram.Definition? {
            let meaning = getMeaning(controlToken(name))
            guard case .macro(let macro)? = meaning, let body = standardOutputMacroSymbols(meaning) else { return nil }
            return .init(body: body, isLong: macro.isLong, isProtected: macro.isProtected)
        }
        guard let name = try localParagraphProgram(hook), let program = definition(name) else { return nil }
        var inputs: [RunningParagraphProgram.Definition?] = []
        if program.body.last == .control("par@updaterelative") {
            for key in ["scr@parindent", "scr@parskip", "scr@parfillskip", "f@parindent", "f@parskip", "f@parfillskip"] {
                let value = definition(key)
                guard value != nil || getMeaning(controlToken(key)) == nil else { return nil }
                inputs.append(value)
            }
        }
        return RunningParagraphProgram(name: name, definition: program, relativeInputs: inputs)
    }

    func localParagraphFontHook(_ hook: DocumentHook) throws -> String? {
        guard let transition = standardOutputPageContext?.transition,
              !isPackingRunningPageMaterial, let name = try localParagraphProgram(hook) else { return nil }
        if let packed = transition.runningParagraphTarget {
            return try runningParagraphProgram(hook) == packed ? name : nil
        }
        guard transition.standardFontLocalHookStyle == .empty else { return nil }
        if let request = transition.styleOverride {
            guard request.style == .empty,
                  try hasKernelMeaning(controlToken(request.command), named: "ps@empty") else { return nil }
        } else if !transition.usesLiveEmptyFields || !hasStandardOutputStockRunningMaterial(.empty) { return nil }
        return name
    }
}
