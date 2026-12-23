// TeX patterns adapted under LPPL-1.3c-or-later from cuted 2.0.
// See Notices/Column-strips.md. Match the actual program and its
// delegates, independently of the package name or source location.
enum StripColumnOutput {
    static let dispatch = #"{\let\par\@@par\ifnum\outputpenalty<-\@M\@specialoutput\else\@makecol\@opcol\@startcolumn\@whilesw\if@fcolmade\fi{\@opcol"#
        + #"\@startcolumn}\fi\ifnum\outputpenalty>-\@Miv\ifdim\@colroom<1.5\baselineskip\ifdim\@colroom<\textheight"#
        + #"\@latex@warning@no@line{Text page \thepage\space contains only floats}\if@lastviper\else\@emptycol\fi\if@twocolumn"#
        + #"\if@firstcolumn\else\@emptycol\fi\fi\global\@lastviperfalse\else\global\vsize\@colroom\fi\else\global\vsize\@colroom\fi\else"#
        + #"\ifnum\outputpenalty<-\@Mv\global\vsize\maxdimen\else\global\vsize\@colroom\fi\fi}"#

    static let special = #"\ifnum\outputpenalty>-\@Mii\@doclearpage\else\ifnum\outputpenalty<-\@Miii\ifnum\outputpenalty<-\@MM\deadcycles\z@\fi\ifnum"#
        + #"\outputpenalty=-\@Mv\@viperoutput\ifnum\outputpenalty<\z@\if@nobreak\else\addpenalty\interlinepenalty\fi\fi\else\global"#
        + #"\setbox\@holdpg\vbox{\unvbox\@cclv}\fi\else\global\setbox\@holdpg\vbox{\unvbox\@holdpg\unvbox\@cclv\setbox\@tempboxa\lastbox"#
        + #"\unskip}\@pagedp=\dp\@holdpg\@pageht=\ht\@holdpg\unvbox\@holdpg\@next\@currbox\@currlist{\ifnum\count\@currbox>\z@\advance"#
        + #"\@pageht\@pagedp\ifvoid\footins\else\advance\@pageht by\ht\footins\advance\@pageht by\skip\footins\advance\@pageht by\dp"#
        + #"\footins\fi\ifvbox\@kludgeins\ifdim\wd\@kludgeins=\z@\advance\@pageht by\ht\@kludgeins\fi\fi\@reinserts\@addtocurcol\else"#
        + #"\@reinserts\@addmarginpar\fi}\@latexbug\ifnum\outputpenalty<\z@\if@nobreak\else\addpenalty\interlinepenalty\fi\fi\fi\fi"#

    static let pair = #"\if@firstcolumn\global\@firstcolumnfalse\global\setbox\@leftcolumn\copy\@outputbox\splitmaxdepth\maxdimen\vbadness\maxdimen"#
        + #"\setbox\@outputbox\vbox{\unvbox\@outputbox\unskip}\setbox\@outputbox\vsplit\@outputbox to\maxdimen\toks@\expandafter{"#
        + #"\topmark}\xdef\@firstcoltopmark{\the\toks@}\toks@\expandafter{\splitfirstmark}\xdef\@firstcolfirstmark{\the\toks@}\ifx"#
        + #"\@firstcolfirstmark\@empty\global\let\@setmarks\relax\else\gdef\@setmarks{\let\firstmark\@firstcolfirstmark\let\topmark"#
        + #"\@firstcoltopmark}\fi\else\global\@firstcolumntrue\setbox\@outputbox\vbox{\hb@xt@\textwidth{\hb@xt@\columnwidth{\box"#
        + #"\@leftcolumn\hss}\hfil{\normalcolor\vrule\@width\columnseprule}\hfil\hb@xt@\columnwidth{\box\@outputbox\hss}}}\ifvoid"#
        + #"\hold@viper\else\setbox\@outputbox\vbox to\textheight{\box\hold@viper\box\@outputbox\vss}\fi\@combinedblfloats\@setmarks"#
        + #"\@outputpage\begingroup\@dblfloatplacement\@startdblcolumn\@whilesw\if@fcolmade\fi{\@outputpage\@startdblcolumn}\ifvoid"#
        + #"\@viper\else\global\setbox\@viper\vbox{\vskip-\stripsep\unvbox\@viper}\@viperoutput\fi\endgroup\fi"#

    static let reset = #"\let\if@lastviper\iffalse"#

    private static let routine = Result { try EngineJob.standardOutputFontSymbols(dispatch) }
    static let columns = Result { try EngineJob.standardOutputFontSymbols(pair) }
    static let open = #"\ifinner\@parmoderr\viper@penalty\z@\else\viper@penalty=-\@Mv\fi\global\setbox\@viper\vbox\bgroup\hsize\textwidth"#
        + #"\@parboxrestore\col@number=\@ne\vrule height\topskip width\z@ depth\z@"#

    static let finish = #"\egroup\ifnum\viper@penalty<-\@Mii\penalty-\@Miv\ifvmode\@tempdima\prevdepth\vbox{}\prevdepth\@tempdima\penalty-\@Mv\relax"#
        + #"\else\par\penalty-\@Mv\noindent\fi\fi"#

    static let output = #"\global\setbox\@holdpg\vbox{\unvbox\@holdpg\unvbox\@cclv\setbox\@tempboxa\lastbox\unskip}\@pagedp=\dp\@holdpg\@pageht=\ht"#
        + #"\@holdpg\ifvoid\@viper\else\advance\@pageht by\@pagedp\ifvoid\footins\else\advance\@pageht by\ht\footins\advance\@pageht by"#
        + #"\skip\footins\advance\@pageht by\dp\footins\fi\ifvbox\@kludgeins\ifdim\wd\@kludgeins=\z@\advance\@pageht by\ht\@kludgeins\fi"#
        + #"\fi\@reinserts\@addviper\fi"#

    static let stripStart = Result { try EngineJob.standardOutputFontSymbols(open) }
    static let stripEnd = Result { try EngineJob.standardOutputFontSymbols(finish) }
    static let stripOutput = Result { try EngineJob.standardOutputFontSymbols(output) }
    static let actions = Result { try EngineJob.standardOutputFontSymbols(special) }
    // \@outputdblcol starts the next page with the rest of a split strip.
    static let remainder = Result { try EngineJob.standardOutputFontSymbols(
        #"\begingroup\global\setbox\@viper\vbox{\vskip-\stripsep\unvbox\@viper}\@viperoutput\endgroup"#
            + #"\global\@colroom\@colht\global\vsize\@colroom"#) }
    static let clearFlag = Result { try EngineJob.standardOutputFontSymbols(reset) }

    static func matches(_ tokens: [TeXToken]) -> Bool {
        guard let expected = try? routine.get(), tokens.count == expected.count else { return false }
        return tokens.elementsEqual(expected) {
            $0.symbol == $1 && !$0.protected && !$0.frozenRelax && !$0.alignmentEnd
        }
    }
}

extension EngineJob {
    var usesStripOutput: Bool {
        state.customOutputAt == nil && StripColumnOutput.matches(state.tokenLists[Self.outputRegister] ?? [])
    }

    func hasStripPair() throws -> Bool {
        try standardOutputMacroSymbols(getMeaning(controlToken("@outputdblcol"))) == StripColumnOutput.columns.get()
    }

    // An ordinary pair does not unpack a strip. Recheck the live switch,
    // held registers and helpers at the break, not just at installation.
    // Never consume a pending full-width box as an empty column.
    func validateStripOutput(transferring: Bool = false) throws {
        guard inTwoColumns, !engineProfile.isJapanese, state.globalDefinitions == 0,
              afterAssignmentToken == nil, state.lineNumberOutputAt == nil,
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              try hasStripPair() || (!transferring && runsFlushPair && savedFlushPairMatches()),
              try standardOutputMacroSymbols(getMeaning(controlToken("@specialoutput"))) == StripColumnOutput.actions.get(),
              try standardOutputMacroSymbols(getMeaning(controlToken("@lastviperfalse"))) == StripColumnOutput.clearFlag.get(),
              case .alias(.control(let last))? = getMeaning(controlToken("if@lastviper")),
              last == (stripKeepsEmptyColumn ? "iftrue" : "iffalse"),
              case .mathCharacterConstant(10_005)? = getMeaning(controlToken("@Mv")),
              case .characterConstant(let held)? = getMeaning(controlToken("hold@viper")),
              case .characterConstant(let next)? = getMeaning(controlToken("@viper")),
              held != next, min(held, next) > 51, Int64(max(held, next)) <= state.counts[14, default: 0],
              [held, next].allSatisfy({ $0 >= 256 || Int64($0) < state.counts[20, default: 0] }),
              stripRegistersMatch(held: held, next: next, transferring: transferring) else {
            throw fail("Changed column output or pending full-width strip is unsupported")
        }
        try validateColumnColorReset()
        for name in ["@opcol", "@firstcolumntrue", "@firstcolumnfalse", "@outputpage", "@outputbox",
                     "@leftcolumn", "@M", "@Mii", "@Miii", "@Miv", "@MM", "z@", "maxdimen",
                     "hb@xt@", "@width", "@combinedblfloats", "@dblfloatplacement", "@startdblcolumn",
                     "@whilesw", "@empty", "@emptycol", "@doclearpage", "@startcolumn",
                     "let", "def", "gdef", "xdef", "global", "ifnum", "ifdim", "ifvoid", "ifx",
                     "iftrue", "iffalse", "else", "fi", "outputpenalty", "vsize", "@colroom",
                     "setbox", "vbox", "unvbox", "unskip", "vsplit", "copy", "box", "hss", "hfil",
                     "vrule", "vbadness", "splitmaxdepth", "toks@", "expandafter", "the", "relax",
                     "firstmark", "topmark", "splitfirstmark", "columnwidth", "textwidth", "columnseprule",
                     "textheight", "baselineskip", "begingroup", "endgroup"] {
            let symbol = TeXSymbol.control(name)
            guard try sameMeaning(getMeaning(controlToken(name)), Self.kernelControlMeaning(name),
                                  leftSymbol: symbol, rightSymbol: symbol) else {
                throw fail("Changed helper in strip column output: " + name)
            }
        }
    }
}
