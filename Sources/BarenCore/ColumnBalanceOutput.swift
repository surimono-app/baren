// TeX patterns adapted under LPPL-1.3c-or-later from balance 4.3.
// See Notices/Balanced-columns.md. Recognize the commands that actually
// run at the break, including the saved alias installed by \balance.
enum ColumnBalanceOutput {
    static let dispatch = #"\if@firstcolumn\unvbox\@outputbox\penalty\outputpenalty\global\oldvsize=\@colht\global\multiply\@colht by 2 \global\@BAlanceonetrue\global\@firstcolumnfalse"#
        + #"\else\global\@firstcolumntrue\if@BAlanceone\global\@BAlanceonefalse\@BAlancecol\global\@colht=\oldvsize"#
        + #"\else\PackageWarningNoLine{balance} {You have called \protect\balance\space in second column\MessageBreak Columns might not be balanced}\fi"#
        + #"\setbox\@outputbox\vbox to \@colht{\hbox to\textwidth{\hbox to\columnwidth{\box\@leftcolumn\hss}\hfil\vrule width\columnseprule\hfil\hbox to\columnwidth{\box\@outputbox\hss}}\vfil}"#
        + #"\@combinedblfloats\@outputpage\begingroup\@dblfloatplacement\@startdblcolumn\@whilesw\if@fcolmade\fi{\@outputpage\@startdblcolumn}\endgroup\fi"#
    static let split = #"\if@twocolumn\setbox0=\vbox{\unvbox\@outputbox} \@tempdima=\ht0 \advance\@tempdima by \topskip\advance\@tempdima by -\baselineskip\divide\@tempdima by 2 \splittopskip=\topskip"#
        + #"{\vbadness=\@M\loop\global\setbox3=\copy0 \global\setbox1=\vsplit3 to \@tempdima\ifdim\ht3>\@tempdima\global\advance\@tempdima by 1pt \repeat} "#
        + #"\setbox\@leftcolumn=\vbox to \@tempdima{\unvbox1\vfil} \setbox\@outputbox=\vbox to \@tempdima{\dimen2=\dp3\unvbox3\kern-\dimen2 \vfil} \fi"#

    static let commands = Result { try [dispatch, split, #"\let\if@BAlanceone\iftrue"#,
        #"\let\if@BAlanceone\iffalse"#].map(EngineJob.standardOutputFontSymbols) }
}

extension EngineJob {
    var hasStockColumnPair: Bool {
        if runsFlushPair { return (try? savedFlushPairMatches()) == true }
        if usesStripOutput { return (try? hasStripPair()) == true }
        guard let active = getMeaning(controlToken("@outputdblcol")) else { return true }
        if case .undefined = active, mayFlushColumns, case .undefined? = getMeaning(controlToken("saved@orig@@outputdblcol")) { return true }
        // \nobalance restores a saved undefined control in the native format.
        if case .undefined = active, case .undefined? = getMeaning(controlToken("@@utputdblcol")) { return true }
        return false
    }

    func columnBalanceSettings() throws -> ColumnBalanceSettings? {
        if usesStripOutput {
            try validateStripOutput()
            return nil
        }
        guard !hasStockColumnPair else { return nil }
        let patterns = try ColumnBalanceOutput.commands.get()
        guard standardOutputMacroSymbols(getMeaning(controlToken("@outputdblcol"))) == patterns[0] else {
            throw fail("Changed two-column output is unsupported")
        }
        guard standardOutputMacroSymbols(getMeaning(controlToken("@BAlancecol"))) == patterns[1],
              standardOutputMacroSymbols(getMeaning(controlToken("@BAlanceonetrue"))) == patterns[2],
              standardOutputMacroSymbols(getMeaning(controlToken("@BAlanceonefalse"))) == patterns[3],
              case .alias(.control("iffalse"))? = getMeaning(controlToken("if@BAlanceone")),
              case .alias(.control("iftrue"))? = getMeaning(controlToken("if@twocolumn")),
              case .dimensionRegister(let savedHeight)? = getMeaning(controlToken("oldvsize")),
              try isAllocatedOutputDimension(savedHeight),
              let height = state.dimensions["@colht"], height > 0, height <= 1_073_741_823 / 2,
              !engineProfile.isJapanese, state.lineNumberOutputAt == nil,
              state.customOutputAt == nil, state.globalDefinitions == 0, afterAssignmentToken == nil,
              state.savingVDiscards == 0 else {
            throw fail("Changed or unsupported two-column balancing protocol")
        }
        for name in ["@opcol", "@firstcolumntrue", "@firstcolumnfalse", "@outputpage",
                     "@colht", "@tempdima", "@leftcolumn", "@outputbox", "@M",
                     "loop", "repeat", "@combinedblfloats", "@dblfloatplacement", "@startdblcolumn", "@whilesw",
                     "unvbox", "setbox", "vbox", "vsplit", "copy", "vfil", "kern", "penalty", "advance",
                     "multiply", "divide", "global", "let", "ifdim", "iftrue", "iffalse", "else", "fi",
                     "topskip", "baselineskip", "splittopskip", "dimen", "ht", "dp", "outputpenalty",
                     "vbadness", "hbox", "box", "hss", "hfil", "vrule", "columnseprule",
                     "columnwidth", "textwidth", "begingroup", "endgroup"] {
            let symbol = TeXSymbol.control(name)
            guard try sameMeaning(getMeaning(controlToken(name)), Self.kernelControlMeaning(name),
                                  leftSymbol: symbol, rightSymbol: symbol) else {
                throw fail("Changed helper in balanced column output: " + name)
            }
        }
        try setDimension(.numbered(savedHeight), height, global: true)
        return ColumnBalanceSettings(goal: height * 2, topSkip: glue(.parameter("topskip")), baseline: glue(.parameter("baselineskip")).widthSP,
                                     splitMaxDepth: state.dimensions["splitmaxdepth", default: 1_073_741_823])
    }

    func finishColumnBalance(_ split: BalancedColumnSplit, marks: [TeXPageMark]) throws {
        // The requeued penalty starts a second output before any further
        // input is read. Both scratch lists have been unboxed at shipout.
        guard explicitOutput.deadCycles < state.maxDeadCycles else {
            throw fail("Output loop during balanced column output")
        }
        explicitOutput.deadCycles += 1
        if standardOutputDimensions != nil { standardOutputDimensions = split.dimensions }
        updateOutputColumnDimensions((height: split.dimensions.goal / 2, room: split.dimensions.goal))
        storeBox(nil, in: 1, global: true)
        storeBox(nil, in: 3, global: true)
        splitMarks = TeXMarkSnapshot()
        splitMarks.advance(marks)
        splitDiscardList.removeAll(keepingCapacity: true)
        assign(.control("if@firstcolumn"), .alias(.control("iftrue")), global: true)
        if case .dimensionRegister(let scratch)? = getMeaning(controlToken("@tempdima")) {
            try setDimension(.numbered(scratch), split.height, global: split.advanced)
        }
        balancedColumnActive = true
    }
}
