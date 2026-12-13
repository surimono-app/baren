// Style checks adapted from amsclass.dtx. LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md.
extension EngineJob {
    private static let indexedEmptyStyle: Result<[TeXSymbol], Error> = Result {
        try standardOutputFontSymbols(
            #"\let\@mkboth\@gobbletwo\let\@oddhead\@empty\let\@evenhead\@empty"#
            + #"\let\@oddfoot\@empty\let\@evenfoot\@empty\global\topskip\normaltopskip"#)
    }

    private static let indexedPlainStyle: Result<[TeXSymbol], Error> = Result {
        try standardOutputFontSymbols(
            #"\ps@empty\def\@oddfoot{\normalfont\scriptsize\hfil\thepage\hfil}\let\@evenfoot\@oddfoot"#)
    }

    private static let indexedFirstPageStyle: Result<[TeXSymbol], Error> = Result {
        try standardOutputFontSymbols(
            #"\ps@plain\def\@oddfoot{\normalfont\scriptsize\hfil\thepage\hfil\global\topskip\normaltopskip}"#
            + #"\let\@evenfoot\@oddfoot\def\@oddhead{\@serieslogo\hss}\let\@evenhead\@oddhead"#)
    }

    // A stock empty page omits both running fields. Recheck the
    // selected program at output, when a late definition could add a
    // destination or a write. Do not expand dormant fields or overrides.
    func checkEmptyRunningFields(_ transition: StandardOutputTransition) throws {
        if transition.usesLiveEmptyFields, !emptyRunningMaterial {
            throw fail("Changed running material on an empty page style is unsupported")
        }
        guard let request = transition.styleOverride, request.style == .empty else { return }
        if request.resetsTopSkip {
            try checkClassStyleOverride(transition)
            return
        }
        guard standardOutputMacroSymbols(getMeaning(controlToken("@empty"))) == [],
              isOriginalPrimitive(controlToken("let")),
              try hasKernelMeaning(controlToken(request.command), named: "ps@empty")
                || clearsRunningFields(request.command) else {
            throw fail("Changed one-page empty style is unsupported")
        }
    }

    // A conference title may define a draft footer or a running head
    // and then clear it for the selected options. Interpret only local,
    // literal field assignments and Boolean branches. An overwritten
    // definition is inert data. A surviving field must still be empty.
    private func clearsRunningFields(_ command: String) throws -> Bool {
        let program = getMeaning(controlToken(command))
        guard let symbols = standardOutputMacroSymbols(program),
              case .macro(let macro)? = program,
              macro.body.allSatisfy({ !$0.alignmentEnd && $0.symbol != .loaderBoundary }) else { return false }
        if symbols == [.control("ps@empty")] {
            return try hasKernelMeaning(controlToken("ps@empty"), named: "ps@empty")
        }
        let fields = ["@oddhead", "@oddfoot", "@evenhead", "@evenfoot"]
        var filled = Set<String>()
        for field in fields {
            // Partial execution must not change how a later skipped branch
            // recognizes a conditional alias.
            let token = controlToken(field)
            if let name = primitiveName(token),
               conditionalCode(name) != nil || ["else", "fi", "or"].contains(name) { return false }
            if standardOutputMacroSymbols(getMeaning(token)) != [] { filled.insert(field) }
        }
        var scopes: [(parent: Bool, hasElse: Bool)] = []
        var active = true
        var i = 0
        try spend(symbols.count)
        while i < symbols.count {
            let symbol = symbols[i]
            let op = primitiveName(TeXToken(symbol: symbol, point: point))
            i += 1
            if let op, conditionalCode(op) != nil {
                guard scopes.count < 32, !active || op == "iftrue" || op == "iffalse" else { return false }
                scopes.append((active, false))
                active = active && op == "iftrue"
                continue
            }
            if op == "else" {
                guard let scope = scopes.last, !scope.hasElse else { return false }
                scopes[scopes.count - 1].hasElse = true
                active = scope.parent && !active
                continue
            }
            if op == "fi" {
                guard let scope = scopes.popLast() else { return false }
                active = scope.parent
                continue
            }
            if !active { continue }
            if symbol.category == 10 || op == "relax" { continue }
            guard i < symbols.count, let field = symbols[i].name, fields.contains(field) else { return false }
            i += 1
            switch symbol {
            case .control("let"):
                if i < symbols.count, symbols[i] == .character("=", 12) { i += 1 }
                guard i < symbols.count, symbols[i] == .control("@empty") else { return false }
                filled.remove(field)
                i += 1
            case .control("def"):
                guard i < symbols.count, symbols[i].category == 1,
                      isOriginalPrimitive(controlToken("def")) else { return false }
                let start = i
                var depth = 1
                i += 1
                while i < symbols.count && depth > 0 {
                    switch symbols[i].category {
                    case 1: depth += 1
                    case 2: depth -= 1
                    case 6: return false
                    default: break
                    }
                    i += 1
                }
                guard depth == 0 else { return false }
                if i - start == 2 { filled.remove(field) } else { filled.insert(field) }
            default: return false
            }
        }
        if sameMeaning(controlToken("if@twoside"), controlToken("iffalse")) {
            filled.remove("@evenhead")
            filled.remove("@evenfoot")
        }
        return scopes.isEmpty && filled.isEmpty
    }

    func hasIndexedFirstPageStyle(_ command: String) throws -> Bool {
        let pattern = try Self.indexedFirstPageStyle.get()
        guard case .macro(let macro)? = getMeaning(controlToken(command)), macro.body.count == pattern.count,
              standardOutputMacroSymbols(.macro(macro)) == pattern else {
            return false
        }
        // The first-page header contains only the logo and a stretchable
        // space. A nonempty logo needs its own running-material program.
        guard standardOutputMacroSymbols(getMeaning(controlToken("@serieslogo"))) == [],
              isOriginalPrimitive(controlToken("hss")), isOriginalPrimitive(controlToken("hfil")) else {
            throw fail("A nonempty first-page series heading is unsupported")
        }
        return true
    }

    // Only the exact local field program plus a single global skip assignment
    // is split across selection and physical output. Recheck both the named
    // alias and the live helpers on the page that consumes the override.
    func hasClassTopSkipReset(_ command: String, style: PageStyle) throws -> Bool {
        guard style == .empty || style == .plain else { return false }
        let body = standardOutputMacroSymbols(getMeaning(controlToken(command)))
        let blank = try Self.indexedEmptyStyle.get()
        if style == .empty {
            guard body == blank else { return false }
        } else {
            let plain = try Self.indexedPlainStyle.get()
            if body != plain {
                guard try hasIndexedFirstPageStyle(command),
                      standardOutputMacroSymbols(getMeaning(controlToken("ps@plain"))) == plain else { return false }
            }
            guard standardOutputMacroSymbols(getMeaning(controlToken("ps@empty"))) == blank else { return false }
        }
        guard standardOutputMacroSymbols(getMeaning(controlToken("@empty"))) == [],
              case .skipRegister? = getMeaning(controlToken("normaltopskip")),
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              ["let", "def", "global", "topskip"].allSatisfy({ isOriginalPrimitive(controlToken($0)) }) else {
            throw fail("Changed register or helper in a one-page top skip reset")
        }
        return true
    }

    func plainStyleMeasurement(_ command: String) throws -> [TeXToken] {
        let name = try hasIndexedFirstPageStyle(command) ? "ps@plain" : command
        guard case .macro(let empty)? = getMeaning(controlToken("ps@empty")),
              case .macro(let plain)? = getMeaning(controlToken(name)),
              try indexedFolioSize() != nil else {
            throw fail("Unsupported one-page class folio")
        }
        // Do not execute the trailing \global\topskip\normaltopskip yet.
        // It belongs to the physical page, not the temporary measuring group.
        let prefix = try empty.body.tokens(in: self).dropLast(3)
        let fields = try plain.body.tokens(in: self).dropFirst()
        return Array(prefix) + fields
    }

    func checkClassStyleOverride(_ transition: StandardOutputTransition) throws {
        guard let request = transition.styleOverride, request.resetsTopSkip else { return }
        guard try hasClassTopSkipReset(request.command, style: request.style) else {
            throw fail("One-page class style changed before shipout")
        }
        if request.style == .plain {
            guard let size = try indexedFolioSize(), size == transition.overrideFolioSize,
                  hasStandardOutputDecimalFolio() else {
                throw fail("Changed or unsupported one-page class folio")
            }
        }
    }

    func applyClassStyleTopSkip(_ transition: StandardOutputTransition) throws {
        guard transition.styleOverride?.resetsTopSkip == true else { return }
        try checkClassStyleOverride(transition)
        guard case .skipRegister(let index)? = getMeaning(controlToken("normaltopskip")) else {
            throw fail("Missing one-page top skip register")
        }
        // The exact first-page footer repeats the same global assignment.
        // validateStandardOutputFonts checks normalfont and its hooks,
        // indexedFolioSize checks the live size selector and table, and the
        // decimal folio cannot change the skip before that second store.
        // Delayed writes see the current value, including a change made after
        // \thispagestyle. Persist the assignment through every TeX save level.
        let value = glue(.numbered(index))
        let first = events.count
        storeGlue(.parameter("topskip"), value, global: true)
        // Only the detached physical builder can accept this event. Return
        // the updated glue through its callback before it processes the suffix.
        guard events.count == first + 1, case .verticalGlue("topskip", value) = events[first] else {
            throw fail("Unexpected side effect during the one-page top skip reset")
        }
        events.removeLast()
    }
}
