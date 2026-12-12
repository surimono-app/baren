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
            guard body == (try Self.indexedPlainStyle.get()),
                  standardOutputMacroSymbols(getMeaning(controlToken("ps@empty"))) == blank else { return false }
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
        guard case .macro(let empty)? = getMeaning(controlToken("ps@empty")),
              case .macro(let plain)? = getMeaning(controlToken(command)),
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
