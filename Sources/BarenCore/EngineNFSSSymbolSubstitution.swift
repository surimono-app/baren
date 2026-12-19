// The font substitution program is adapted from LaTeX ltfssbas.dtx
// under LPPL-1.3c-or-later. See Notices/LaTeX-command-format.md.
extension NFSSBodyFontRequest {
    static func isUprightSymbol(_ fields: [String]) -> Bool {
        fields.count == 4 && fields[0] == "U" && fields[2] == "m" && fields[3] == "n" &&
            (1...32).contains(fields[1].utf8.count) && fields[1].utf8.allSatisfy { (97...122).contains($0) }
    }

    var defaultSymbolKey: String { "U/cmr/m/n/" + sizeText }
}

extension EngineJob {
    static let symbolFallbackDefinitions = #"""
    \let\@wrong@font@char\@empty
    \let\@defaultsubs\relax
    \AddToHook{enddocument/info}[kernel/warnings]{\@defaultsubs}
    \def\wrong@fontshape{%
      \baren@beginsymbolfallback
      \csname D@\f@encoding\endcsname
      \edef\reserved@a{\csname\curr@fontshape\endcsname}%
      \ifx\last@fontshape\reserved@a
        \errmessage{Corrupted NFSS tables}%
      \else
        \let\f@shape\default@shape
        \expandafter\ifx\csname\curr@fontshape\endcsname\relax
          \let\f@series\default@series
          \expandafter\ifx\csname\curr@fontshape\endcsname\relax
            \let\f@family\default@family
            \begingroup\try@load@fontshape\endgroup
          \fi
        \fi
      \fi
      \@font@warning{Font shape `\expandafter\string\reserved@a'
         \expandafter\@gobble\string\@undefined\MessageBreak
         using `\curr@fontshape' instead\@wrong@font@char}%
      \global\let\last@fontshape\reserved@a
      \gdef\@defaultsubs{\@font@warning{Some font shapes were not available, defaults
                                      substituted.\@gobbletwo}}%
      \global\expandafter\expandafter\expandafter\let
        \expandafter\reserved@a\csname\curr@fontshape\endcsname
      \xdef\font@name{\csname\curr@fontshape/\f@size\endcsname}%
      \baren@endsymbolfallback
      \pickup@font}
    """#

    private static let symbolRomanSizes =
        "<5><6><7><8><9><10><12>gen*cmr<10.95>cmr10<14.4>cmr12<17.28><20.74><24.88>cmr17"

    func shouldPickUpUprightSymbol(_ request: NFSSBodyFontRequest) throws -> Bool {
        guard NFSSBodyFontRequest.isUprightSymbol(request.fields) else { return false }
        let descriptor = request.physicalKey.descriptor, family = request.fields[1]
        if family == "cmr" || state.nativeNFSSFontCaches.contains(.control(descriptor)) { return true }
        // An available family, including a file supplied by the project,
        // belongs to the usual loader. Do not replace it with a default.
        guard !Self.hasDeclaredFontFamily(family), !isDefined(.control(descriptor)),
              !isDefined(.control("U+" + family)), try virtualSource("u" + family + ".fd") == nil,
              try virtualSource("U" + family + ".fd") == nil else { return false }
        return true
    }

    func checkUprightSymbolRequest(_ request: NFSSBodyFontRequest) throws {
        guard NFSSBodyFontRequest.isUprightSymbol(request.fields),
              ["5","6","7","8","9","10","12"].contains(request.sizeText),
              state.font.deferredBodySeries == nil, afterAssignmentToken == nil,
              sameMeaning(controlToken("delayed@f@adjustment"), controlToken("@empty")),
              try hasUnchangedBodyFontLoader(), try hasKernelMeaning(controlToken("D@U"), named: "D@U"),
              try latexWarningRoute() != nil,
              primitiveName(controlToken("baren@beginsymbolfallback")) == "baren@beginsymbolfallback",
              primitiveName(controlToken("baren@endsymbolfallback")) == "baren@endsymbolfallback" else {
            throw fail("Unsupported U-encoded upright font request")
        }
        try checkBodyFontExtractionHelpers()
        try checkOmittedBodyFontHelpers(["split@name", "@font@info", "@font@warning", "@wrong@font@char",
                                        "@gobble", "@gobbletwo"])
    }

    // The first pickup creates a shape alias, not a size-specific selector
    // for the requested family. Later requests go through that alias and
    // define their own selector through the ordinary extraction program.
    func checkMissingSymbolShape() throws {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.substitutedSymbolKey == nil, saved.count > acquisition.outerDepth,
              NFSSBodyFontRequest.isUprightSymbol(acquisition.request.fields),
              acquisition.request.fields[1] != "cmr", state.globalDefinitions == 0,
              matchesFontMacro("font@name", body: [controlToken(acquisition.request.key)]),
              standardOutputRelax(acquisition.request.physicalKey.descriptor) else {
            throw fail("Unsupported missing NFSS font shape")
        }
        try checkUprightSymbolRequest(acquisition.request)
    }

    private func hasSymbolRomanShape(_ descriptor: String) -> Bool {
        let setup = [controlToken("hyphenchar"), controlToken("font")] + symbolList("45", point)
        return matchesFontMacro("U+cmr", body: setup) &&
            matchesPlainFontShape("U/cmr/m/n", specification: Self.symbolRomanSizes) &&
            matchesPlainFontShape(descriptor, specification: Self.symbolRomanSizes)
    }

    func recordSymbolFallback() throws {
        guard let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
              acquisition.substitutedSymbolKey == nil, saved.count > acquisition.outerDepth,
              NFSSBodyFontRequest.isUprightSymbol(acquisition.request.fields),
              acquisition.request.fields[1] != "cmr", state.globalDefinitions == 0 else {
            throw fail("Unexpected NFSS font substitution")
        }
        let request = acquisition.request, name = request.physicalKey.descriptor
        let symbol = TeXSymbol.control(name), target = TeXSymbol.control("U/cmr/m/n")
        guard matchesFontMacro("font@name", body: [controlToken(request.defaultSymbolKey)]),
              matchesFontMacro("last@fontshape", body: [controlToken(name)]),
              hasSymbolRomanShape(name),
              saved.allSatisfy({ sameMeaning($0.definitions[symbol], state.definitions[target],
                                             leftSymbol: symbol, rightSymbol: target) }) else {
            throw fail("Unverified NFSS symbol font substitution: " + name)
        }
        recordBodyFontProvenance(symbol)
        nfssBodyAcquisition?.substitutedSymbolKey = request.defaultSymbolKey
    }

    func checkUprightSymbolSelection(_ acquisition: NFSSBodyAcquisition, font: FontInstance) throws {
        let request = acquisition.request, descriptor = request.physicalKey.descriptor
        guard acquisition.stage == .pickup,
              font == FontInstance(name: "cmr" + request.sizeText, size: request.sizeSP),
              matchesFontMacro("font@name", body: [controlToken(acquisition.selectedKey)]),
              descriptor == "U/cmr/m/n" || state.nativeNFSSFontCaches.contains(.control(descriptor)),
              hasSymbolRomanShape(descriptor), fontHyphenCharacters[font, default: 45] == 45 else {
            throw fail("Changed U-encoded roman font selection: " + acquisition.selectedKey)
        }
        try checkUprightSymbolRequest(request)
    }
}
