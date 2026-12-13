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

    // Custom page styles can also clear just the active fields. Only
    // literal local assignments are safe to omit. Re-read both the named
    // style and every field it leaves untouched on the consuming page.
    private func clearsRunningFields(_ command: String) throws -> Bool {
        guard let symbols = standardOutputMacroSymbols(getMeaning(controlToken(command))) else { return false }
        if symbols == [.control("ps@empty")] {
            return try hasKernelMeaning(controlToken("ps@empty"), named: "ps@empty")
        }
        let fields = ["@oddhead", "@oddfoot", "@evenhead", "@evenfoot"]
        var remaining = Set(fields)
        var i = 0
        while i < symbols.count {
            guard i + 1 < symbols.count, let field = symbols[i + 1].name, fields.contains(field) else { return false }
            switch symbols[i] {
            case .control("let") where i + 2 < symbols.count && symbols[i + 2] == .control("@empty"):
                i += 3
            case .control("def") where i + 3 < symbols.count && symbols[i + 2].category == 1
                && symbols[i + 3].category == 2 && isOriginalPrimitive(controlToken("def")):
                i += 4
            default: return false
            }
            remaining.remove(field)
        }
        if sameMeaning(controlToken("if@twoside"), controlToken("iffalse")) {
            remaining.remove("@evenhead")
            remaining.remove("@evenfoot")
        }
        return remaining.allSatisfy { standardOutputMacroSymbols(getMeaning(controlToken($0))) == [] }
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
