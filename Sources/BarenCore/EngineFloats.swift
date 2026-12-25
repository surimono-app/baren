// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Float-related definitions are also described in Notices/LaTeX-float-format.md.
package struct FloatColumnLimits: Sendable {
    var topCount, bottomCount, totalCount: Int64
    let topLimit, bottomLimit, floatPageMinimum: Int64
    var topRatio: Int64 = 0
    var bottomRatio: Int64 = 0
    var floatPageRatio: Int64 = 0

    func forColumn(height: Int64) -> Self {
        Self(topCount: topCount, bottomCount: bottomCount, totalCount: totalCount,
             topLimit: height * topRatio / 65536, bottomLimit: height * bottomRatio / 65536,
             floatPageMinimum: height * floatPageRatio / 65536, topRatio: topRatio, bottomRatio: bottomRatio,
             floatPageRatio: floatPageRatio)
    }
}

package enum FloatQuota: Int, Sendable {
    // Offsets from the format's c@topnumber count register.
    case top = 6, bottom = 4, total = 3

    var registerName: String {
        switch self {
        case .top: "@topnum"
        case .bottom: "@botnum"
        case .total: "@colnum"
        }
    }
}

struct FloatQuotas {
    var top, bottom, total: Int64?
}

package struct FloatPlacement: Sendable {
    let type: Int64
    let spanning: Bool
    let options: String
    let boxWidth: Int64?
    let register: NativeFloatRegister?
    let pageSkips: FloatPageSkips
    let floatSep, textSep, inTextSep: TeXGlue
    let nextColumn: FloatColumnLimits
    let minimumText: Int64
    let minimumTextRatio: Int64

    // LaTeX's \@bitor divides each earlier box count by the incoming
    // type (both scaled by 32) and tests the quotient for oddness. The
    // low five placement bits never change that quotient. This reduces
    // to equality for powers of two, but the test is directional for
    // other types, such as algorithm2e's 10.
    func blocked(by earlier: Int64) -> Bool {
        (earlier / type) & 1 != 0
    }
}

extension EngineJob {
    // A real float closes a vbox. If the saved action starts a paragraph,
    // finish it before the simulated box group restores the outer baseline.
    static let floatNoBreakDefinitions = #"""
    \let\outer@nobreak\@empty
    \def\@setnobreak{%
      \if@nobreak
        \let\outer@nobreak\@nobreaktrue
        \@nobreakfalse
      \fi}
    """#

    // The class can close an inline float with its own adjustment and
    // restore the saved space factor. Keep the format line numbers stable.
    private static let floatSpaceDefinition =
        #"\def\@Esphack{\relax\ifhmode\spacefactor\@savsf\ifdim\@savsk>\z@"# +
        #"\nobreak\hskip\z@skip\@ignoretrue\ignorespaces\fi\fi}"#

    // Keep @xfloat a real, late-bound macro: classes save it with \let,
    // intercept the raw option and delegate to the saved opener. Only the
    // two-column path widens the box, after the whole class hook returns.
    static let floatOpenerDefinitions = #"""
    \def\@xfloat#1[#2]{\ifhmode\@bsphack\fi\baren@float{#1}{#2}}\#(floatSpaceDefinition)
    \def\@dbflt#1{\@ifnextchar[{\@xdblfloat{#1}}{\@xdblfloat{#1}[tp]}}
    \def\@xdblfloat#1[#2]{\@xfloat{#1}[#2]\hsize\textwidth\linewidth\textwidth}
    """#

    static let floatSuppressionDefinitions = #"""
    \def\suppressfloats{\baren@checkfloatquota\@ifnextchar[\@flstop{\global\@colnum\z@}}
    \def\@flstop[#1]{%
      \if t#1\global\@topnum\z@\fi
      \if b#1\global\@botnum\z@\fi}
    """#

    // Keep the embedded kernel's source lines stable for diagnostics.
    // A class can save or replace the public callback. The stock command
    // also works when called directly on a class-owned box register.
    private static let largeFloatDefinitions =
        #"\def\@largefloatcheck{\baren@checklargefloat}"# +
        #"\def\baren@measurefloat{\ifdim\ht\@currbox>\textheight"# +
        #"\@tempdima-\textheight\advance\@tempdima\ht\@currbox"# +
        #"\@latex@warning{Float too large for page by \the\@tempdima}"# +
        #"\ht\@currbox\textheight\fi}"#

    static let floatDefinitions = #"""
    \def\@floatplacement{\global\@topnum\c@topnumber
      \global\@toproom\topfraction\@colht
      \global\@botnum\c@bottomnumber
      \global\@botroom\bottomfraction\@colht
      \global\@colnum\c@totalnumber
      \@fpmin\floatpagefraction\@colht}
    \def\@dblfloatplacement{\global\@dbltopnum\c@dbltopnumber
      \global\@dbltoproom\dbltopfraction\@colht
      \@textmin\@colht\advance\@textmin-\@dbltoproom
      \@fpmin\dblfloatpagefraction\textheight
      \@fptop\@dblfptop\@fpsep\@dblfpsep\@fpbot\@dblfpbot
      \def\f@depth{1sp}}
    \def\@float#1{\@ifnextchar[{\@xfloat{#1}}{\edef\reserved@a{\noexpand\@xfloat{#1}[\csname fps@#1\endcsname]}\reserved@a}}
    \def\@dblfloat{\if@twocolumn\baren@spanningfloat\expandafter\@dbflt\else\expandafter\@float\fi}
    \countdef\@floatpenalty=171 \def\@endfloatbox{\par\baren@endfloatbody\@minipagefalse\outer@nobreak\ifhmode\@@par\fi\baren@endfloatinner\endgroup\baren@packfloat}\#(largeFloatDefinitions)\def\end@float{\@endfloatbox\ifnum\@floatpenalty<\z@\@largefloatcheck\fi\baren@endfloat}
    \let\baren@stockendfloat\end@float\def\end@dblfloat{\if@twocolumn\baren@finishspan\expandafter\baren@stockendfloat\else\expandafter\end@float\fi}
    \def\caption{\baren@checkcaption\refstepcounter\@captype\@dblarg{\@caption\@captype}}
    \long\def\@caption#1[#2]#3{\par
      \addcontentsline{\csname ext@#1\endcsname}{#1}{\protect\numberline{\csname the#1\endcsname}{\ignorespaces #2}}%
      \begingroup\@parboxrestore\if@minipage\@setminipage\fi\normalsize
      \@makecaption{\csname fnum@#1\endcsname}{\ignorespaces #3}\par\endgroup}
    \protected\def\nobreakspace{\leavevmode\nobreak\ }
    \protected\def~{\nobreakspace}
    \def\@minipagetrue{\global\let\if@minipage\iftrue}
    \def\@minipagefalse{\global\let\if@minipage\iffalse}
    \@minipagefalse
    \def\@setminipage{\@minipagetrue\everypar{\@minipagefalse\everypar{}}}
    \def\@parboxrestore{\let\par\@@par\let\if@nobreak\iffalse\let\if@noskipsec\iffalse
      \parindent=0pt\parskip=0pt\everypar{}\linewidth\hsize
      \@totalleftmargin=0pt\leftskip=0pt\rightskip=0pt\parfillskip=0pt plus 1fil
      \lineskip\normallineskip\lineskiplimit\normallineskiplimit\baselineskip\normalbaselineskip
      \tolerance=9999 \emergencystretch=3em\hfuzz=.5pt\vfuzz\hfuzz}
    \def\@floatboxreset{\normalfont\normalsize\@setminipage}
    """#

    func floatFraction(_ name: String, base: String = "textheight") throws -> Int64 {
        try scanArgument([controlToken(name), controlToken(base)]) { try readDimension() }
    }

    func floatColumnLimits() throws -> FloatColumnLimits {
        try FloatColumnLimits(topCount: Int64(state.counts[firstFloatCountRegister] ?? 2),
            bottomCount: Int64(state.counts[firstFloatCountRegister + 1] ?? 1), totalCount: Int64(state.counts[firstFloatCountRegister + 2] ?? 3),
            topLimit: floatFraction("topfraction"), bottomLimit: floatFraction("bottomfraction"),
            floatPageMinimum: floatFraction("floatpagefraction"),
            topRatio: floatFraction("topfraction", base: "p@"), bottomRatio: floatFraction("bottomfraction", base: "p@"),
            floatPageRatio: floatFraction("floatpagefraction", base: "p@"))
    }

    // Both formats use the same offsets from c@topnumber. In Japanese
    // LaTeX the entire block starts four count registers earlier.
    var firstFloatCountRegister: Int { engineProfile.isJapanese ? 181 : 185 }

    // The format reserves these three count registers separately from its
    // c@...number defaults, which apply when the next column starts.
    func liveFloatQuota(_ index: Int) -> FloatQuota? {
        guard document, pageProfileActive,
              let quota = FloatQuota(rawValue: firstFloatCountRegister - index),
              case .countRegister(index)? = getMeaning(controlToken(quota.registerName)) else { return nil }
        return quota
    }

    // The next column can begin at a natural page break without any
    // intervening figure or explicit penalty. Track its three defaults
    // independently of the slots remaining in the current column.
    func emitFloatDefaults(resetCurrent: Bool = false) {
        let start = firstFloatCountRegister
        let top = state.counts[start] ?? 2
        let bottom = state.counts[start + 1] ?? 1
        let total = state.counts[start + 2] ?? 3
        emit(.outputParameter(.floatDefaults(top: top, bottom: bottom, total: total,
                                            resetCurrent: resetCurrent), global: true))
        if resetCurrent { publishFloatQuotas(.init(top: top, bottom: bottom, total: total)) }
    }

    var tracksColumnQuotas: Bool { document && pageProfileActive && canUpdateFloatQuotas }

    var canUpdateFloatQuotas: Bool {
        explicitOutput.activeDimensions == nil && standardOutputDimensions == nil && io.shippingPage == nil
            && !isRunningNativeCustomOutput && !isMeasuringNativeColumn && !isPackingStandardOutputLayer
            && !isApplyingPageCounterActions
    }

    func checkFloatQuotaContext() throws {
        guard canUpdateFloatQuotas else {
            throw fail("Float suppression in output callbacks is unsupported")
        }
        for quota in [FloatQuota.top, .bottom, .total] {
            guard liveFloatQuota(firstFloatCountRegister - quota.rawValue) == quota else {
                throw fail("Float suppression requires stock LaTeX column counters")
            }
        }
    }

    // The ordinary builder normally postpones its next-column reservations
    // until the first contribution. A source read or write of a live quota
    // or maxdepth must see those placements first, even after newpage.
    func synchronizeFloatQuotas() throws {
        guard canUpdateFloatQuotas else { return }
        try synchronizeOutputParameters()
        if pageProbe?.pendingFloatReservations == true {
            emit(.outputParameter(.synchronizeFloatQuotas, global: true))
            try synchronizeOutputParameters()
        }
    }

    func publishFloatQuotas(_ quotas: FloatQuotas) {
        for (quota, value) in [(FloatQuota.top, quotas.top), (.bottom, quotas.bottom), (.total, quotas.total)] {
            guard let value else { continue }
            let index = firstFloatCountRegister - quota.rawValue
            guard case .countRegister(index)? = getMeaning(controlToken(quota.registerName)) else { continue }
            state.counts[index] = value
            for frame in saved.indices { saved[frame].counts[index] = value }
        }
    }

    func spanningFloatLimits() throws -> FloatColumnLimits {
        try FloatColumnLimits(topCount: Int64(state.counts[firstFloatCountRegister + 3] ?? 2), bottomCount: 0, totalCount: 0,
            topLimit: floatFraction("dbltopfraction"), bottomLimit: 0, floatPageMinimum: floatFraction("dblfloatpagefraction"))
    }

    func markSpanningSettingsChanged(global: Bool) {
        spanningSettingsDirty = true
        if !global && !saved.isEmpty { localSpanningSettings.insert(saved.count) }
    }

    private var floatPenaltyIndex: Int { engineProfile.isJapanese ? 167 : 171 }

    var packedFloatRegister: Int? {
        floatConstruction.packedBox?.register?.number
    }

    // A class may temporarily check an ordinary box inside the callback.
    // Skip the stock check only for our actual sentinel binding.
    var hasUnrepresentedFloatBinding: Bool {
        guard case .macro(let current)? = getMeaning(controlToken("@currbox")),
              current.prefix.isEmpty, current.delimiters.isEmpty, current.body.count == 1,
              current.body[0].symbol == .control("baren@nofloatregister") else { return false }
        return primitiveName(current.body[0]) == "baren@nofloatregister"
    }

    func validateFloatSubmission() throws {
        guard let job = floatConstruction.packedBox else {
            throw fail("Float close requires a matching \\@endfloatbox")
        }
        guard case .countRegister(floatPenaltyIndex)? = getMeaning(controlToken("@floatpenalty")),
              state.counts[floatPenaltyIndex] == job.penalty else {
            throw fail("Changed float penalty before submission is unsupported")
        }
        if let register = job.register {
            guard case .macro(let current)? = getMeaning(controlToken("@currbox")),
                  current.prefix.isEmpty, current.delimiters.isEmpty, current.body.count == 1,
                  current.body[0].symbol == register.tokens[1].symbol,
                  case .characterConstant(register.number)? = getMeaning(register.tokens[1]),
                  state.boxes[register.number] == nil, state.counts[register.number] == register.placement else {
                throw fail("Changed float register before submission is unsupported")
            }
        } else {
            guard hasUnrepresentedFloatBinding else {
                throw fail("Rebinding an unrepresented float register is unsupported")
            }
        }
    }

    // Callers must run validateFloatSubmission before handing off the box. The
    // class-owned path has already populated the register at this point.
    func releasePackedFloat() throws {
        guard floatConstruction.submit() else {
            throw fail("Float close requires a matching \\@endfloatbox")
        }
    }

    func submitFloat() throws {
        guard !floatConstruction.awaitingSpanClose else { throw fail("Spanning float requires its matching close") }
        try checkClassFloats()
        try validateFloatSubmission()
        try releasePackedFloat()
        // The inner float box temporarily resets if@nobreak. Read it
        // only after that group has closed and resolve any here placement
        // before a following expansion can observe the old flag.
        let noBreak = sameMeaning(controlToken("if@nobreak"), controlToken("iftrue"))
        emit(.endFloat(noBreak: noBreak))
        // Synchronize live single-column registers. The layout admits
        // vertical calls now, but keeps inline calls on their line.
        // Builtin and two-column floats do not reserve TeX registers.
        if noBreak || (!usesBuiltinDocumentClass && !inTwoColumns) { try advanceLayoutProbe() }
    }

    func openFloat(at point: SourcePoint) throws {
        let spanning = floatConstruction.awaitingSpanClose
        try checkClassFloats(allowAppend: true)
        guard document else { throw fail("Float before document body") }
        guard !floatConstruction.hasBox, horizontalBoxGroups.isEmpty, measuredGroups.isEmpty else {
            throw fail("A float requires outer paragraph mode")
        }
        let typeTokens = try argument()
        let kind = try textValue(typeTokens)
        // The delimited macro already consumed the option. Do not rescan
        // an initial bracket in the body or a nested closing bracket.
        var placementTokens = try expandList(argument())
        if placementTokens.isEmpty || (placementTokens.count == 1 && placementTokens[0].symbol.literal == "!") {
            placementTokens += try expandList([controlToken("fps@" + kind)])
        }
        var options = ""
        for token in placementTokens where token.symbol.category != 10 {
            guard let letter = token.symbol.literal, ["h", "t", "b", "p", "!"].contains(letter) else {
                throw fail("Invalid float placement token " + token.symbol.notation)
            }
            options += letter
        }
        func glue(_ index: Int) -> TeXGlue { state.glues[.numbered(index)] ?? TeXGlue() }
        let type = try scanArgument([controlToken("ftype@" + kind)]) { try integer() }
        guard type > 0, type <= 0x7fff_ffff / 32 else {
            throw fail("Float type and placement bits must fit in a positive TeX count")
        }
        guard case .countRegister(floatPenaltyIndex)? = getMeaning(controlToken("@floatpenalty")),
              state.globalDefinitions == 0, afterAssignmentToken == nil else {
            throw fail("A float requires an ordinary LaTeX penalty assignment")
        }
        let penalty: Int64 = try inHorizontalList() ? -10_002 : -10_003
        try writeCount(floatPenaltyIndex, value: penalty, global: false)
        observesFloatQueues = true
        let normalLimits = try floatColumnLimits()
        let limits = try spanning ? spanningFloatLimits() : normalLimits
        if spanning { emit(.spanningFloatLimits(limits)) }
        let placement = try FloatPlacement(type: Int64(type), spanning: spanning, options: options,
            boxWidth: state.dimensions[spanning ? "textwidth" : "columnwidth"],
            register: spanning || inTwoColumns || usesBuiltinDocumentClass ? nil
                : reserveNativeFloatRegister(type: Int64(type), options: options, at: point),
            pageSkips: FloatPageSkips(spanning: spanning, read: glue),
            floatSep: glue(spanning ? 41 : 38), textSep: glue(spanning ? 42 : 39),
            inTextSep: glue(40), nextColumn: limits, minimumText: floatFraction("textfraction"),
            minimumTextRatio: floatFraction("textfraction", base: "p@"))
        guard floatConstruction.open(register: placement.register, penalty: penalty) else {
            throw fail("A float requires outer paragraph mode")
        }
        if placement.register == nil {
            // Never expose a stale caller-owned box through a class hook.
            // This binding lasts through both callbacks, not just the body.
            setTokenMacro("@currbox", [controlToken("baren@nofloatregister")])
        }
        // The class can compare the original macro body with \ifx.
        setTokenMacro("@captype", typeTokens)
        emit(.beginFloat(placement, point))
        try push([controlToken("begingroup"), controlToken("hsize"), controlToken("columnwidth"),
                  controlToken("@parboxrestore"), controlToken("@floatboxreset")])
    }

}
