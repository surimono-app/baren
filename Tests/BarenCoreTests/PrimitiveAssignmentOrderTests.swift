import XCTest
@testable import BarenCore

final class PrimitiveAssignmentOrderTests: XCTestCase {
    private func trace(_ body: String, profile: BarenEngineProfile = .dvi) throws -> [String] {
        let source = #"""
        \documentclass{probe}\makeatletter
        \count170=1\relax\def\Observe{\typeout{PFX:HOOK:\the\count170}}
        \begin{document}\#(body)\noindent X\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                    fontProfile: .computerModern, engineProfile: profile)
        return doc.messages.filter { $0.hasPrefix("PFX:") }
    }

    func testDefinitionPrefixesSurviveAliasesRepetitionAndExpansion() throws {
        let body = #"""
        \let\Across\global\let\Guarded\protected\def\More{\long\relax\long\outer}
        \protected\long\outer\def\Expected{A}
        \protected\long\def\Inner{A}
        \protected\outer\def\Short{A}
        \long\outer\def\Expandable{A}
        \begingroup\afterassignment\Observe
        \Guarded\Across\space\relax\More\Across\def\Actual{A}
        \def\Local{A}\count170=2
        \ifx\Actual\Expected\typeout{PFX:IN}\fi
        \ifx\Local\Expected\typeout{PFX:LEAK}\fi
        \ifx\Actual\Inner\typeout{PFX:INNER}\fi
        \ifx\Actual\Short\typeout{PFX:SHORT}\fi
        \ifx\Actual\Expandable\typeout{PFX:EXPANDABLE}\fi
        \endgroup
        \ifx\Actual\Expected\typeout{PFX:OUT}\fi
        \ifdefined\Local\typeout{PFX:GLOBAL}\fi
        """#
        XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:IN", "PFX:OUT"])
    }

    func testMixedMacroPrefixesRejectNonDefinitions() throws {
        for name in ["long", "protected", "outer"] {
            for target in [#"\count170=8"#, #"\dimen1=2pt"#, #"\toks0={}"#] {
                let body = #"\global\"# + name + #"\relax"# + target
                XCTAssertThrowsError(try trace(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("Expected a macro definition"), body)
                }
            }
        }
    }

    func testEffectiveScopeIsIndependentOfMacroPrefixes() throws {
        for (value, definition, survives) in [(-1, #"\global\long\xdef"#, false),
                                              (0, #"\long\global\edef"#, true),
                                              (0, #"\long\edef"#, false),
                                              (1, #"\long\edef"#, true)] {
            let body = #"""
            \long\def\Expected{A}
            \begingroup\globaldefs=\#(value)\relax
            \#(definition)\Actual{A}
            \globaldefs=0\relax
            \ifx\Actual\Expected\typeout{PFX:IN}\fi
            \endgroup
            \ifx\Actual\Expected\typeout{PFX:OUT}\fi
            """#
            XCTAssertEqual(try trace(body), survives ? ["PFX:IN", "PFX:OUT"] : ["PFX:IN"], definition)
        }
    }

    func testAfterAssignmentObservesTheFirstAssignmentOnly() throws {
        for (command, profile) in [
            (#"\chardef\letter=65 "#, BarenEngineProfile.dvi),
            (#"\setbox2=\hbox{}"#, .pdfTeX),
            (#"\prevdepth=2pt "#, .dvi),
            (#"\global\prevdepth=2pt "#, .pdfTeX),
            (#"\global\prevdepth=2pt "#, .upTeX),
            (#"\kchardef\letter="C6FC "#, .pTeX),
            (#"\global\kchardef\letter="C6FC "#, .pTeX)
        ] {
            let body = #"\afterassignment\Observe"# + command + #"\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body, profile: profile), ["PFX:HOOK:1", "PFX:NEXT:2"], command)
        }
    }

    func testHyphenationDeclarationFinishesBeforeTheNextAssignment() throws {
        let contexts = [
            ("", ""), ("{", "}"), (#"\noindent X"#, #"Y\par"#),
            (#"\setbox0=\vbox{"#, "}"), (#"\setbox0=\vbox{\noindent X"#, #"Y\par}"#),
            (#"\setbox0=\hbox{X"#, "Y}"), (#"\noindent $a+"#, #"b$\par"#),
            (#"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"#, #"}B\cr}}"#)
        ]
        let commands = [#"\hyphenation{abc-def-ghij}"#, #"\global\hyphenation{abc-def-ghij}"#,
                        #"\Alias{abc-def-ghij}"#, #"\global\Alias{abc-def-ghij}"#, #"\hyphenation{}"#]
        // LaTeX, pdfLaTeX, pLaTeX and upLaTeX all fire the hook at 1,
        // including when the empty declaration leaves the table unchanged.
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            for (start, end) in contexts {
                for command in commands {
                    let body = #"\let\Alias\hyphenation"# + start + #"\afterassignment\Observe"# + command
                        + #"\count170=2\relax\typeout{PFX:NEXT:\the\count170}"# + end
                    XCTAssertEqual(try trace(body, profile: profile), ["PFX:HOOK:1", "PFX:NEXT:2"], body)
                }
            }
        }
    }

    func testDeclarationsInBoxesMathAndNoAlignChangeTheFollowingBreaks() throws {
        for declaration in [
            #"\setbox0=\vbox{\hyphenation{abc-def-ghi-jkl}}"#,
            #"\setbox0=\hbox{\hyphenation{abc-def-ghi-jkl}}"#,
            #"\setbox0=\hbox{$a\hyphenation{abc-def-ghi-jkl}+b$}"#,
            #"\setbox0=\vbox{\halign{#\cr A\cr\noalign{\hyphenation{abc-def-ghi-jkl}}B\cr}}"#
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \textwidth=27pt\relax\rightskip=0pt plus1fil\pretolerance=-1
            \begin{document}\#(declaration)\noindent X abcdefghijkl Y\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "Xabc-def-ghijklY", declaration)
        }
    }

    func testPendingTokenAndPrefixDoNotEscapeAnInternalVerticalAssignment() throws {
        for command in [#"\global\pd=3pt "#, #"\global\kdef\marker="C6FC "#] {
            let setup = #"\let\pd\prevdepth\let\kdef\kchardef"#
            let body = #"{\afterassignment\Observe"# + command + #"\count170=9 }\typeout{PFX:END:\the\count170}"#
            for context in [body, #"\setbox2=\vbox{"# + body + "}",
                            #"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + body + #"}B\cr}}"#] {
                XCTAssertEqual(try trace(setup + context, profile: .pTeX), ["PFX:HOOK:1", "PFX:END:1"], context)
            }
        }
    }

    func testAssignmentRecognitionDoesNotEnableOtherProfilesOrModes() {
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .upTeX] {
            XCTAssertThrowsError(try trace(#"\global\kchardef\letter=65 "#, profile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid assignment after global prefix"))
            }
        }
        for body in [#"\noindent A\global\prevdepth=1pt \par"#, #"\noindent $x\prevdepth=1pt$ \par"#] {
            XCTAssertThrowsError(try trace(body)) {
                XCTAssertTrue(String(describing: $0).contains("Previous depth is defined only in vertical mode"))
            }
        }
    }

    func testResolvedCommandsUseTheCorrectCompletionPoint() throws {
        let ordinary = [
            #"\global\long\protected\def\BoxName#1{#1}"#,
            #"\global\let\BoxName\relax"#,
            #"\global\wd2=4pt "#,
            #"\global\parindent=3pt "#,
            #"\global\lineskip=2pt "#,
            #"\global\thinmuskip=1mu "#,
            #"\global\widowpenalty=30 "#,
            #"\global\font\TitleFont=cmr10 "#,
            #"\global\everyhbox={}"#,
            #"\setlength{\parindent}{3pt}"#,
            #"\addtolength{\parindent}{1pt}"#,
            #"\makeatother"#
        ]
        for command in ordinary {
            let body = #"\afterassignment\Observe"# + command + #"\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], command)
        }
    }

    func testBoundRegistersConsumeThePrefixBeforeTheCallback() throws {
        for (definition, value, expected) in [
            (#"\countdef\Bound=171 "#, "42 ", "42"),
            (#"\dimendef\Bound=171 "#, "2pt ", "2.0pt"),
            (#"\skipdef\Bound=171 "#, "2pt plus 3pt ", "2.0pt plus 3.0pt"),
            (#"\muskipdef\Bound=171 "#, "2mu plus 3mu ", "2.0mu plus 3.0mu"),
            (#"\toksdef\Bound=171 "#, "{text}", "text")
        ] {
            let body = definition + #"\let\Copy\Bound\def\watch{\typeout{PFX:IN:\the\Copy}\count170=5 }"#
                + #"{\afterassignment\watch\global\Copy="# + value + #"\typeout{PFX:LOCAL:\the\count170}}"#
                + #"\typeout{PFX:OUT:\the\Bound}\typeout{PFX:CALLER:\the\count170}"#
            let result = try trace(body)
            XCTAssertEqual(result, ["PFX:IN:" + expected, "PFX:LOCAL:5", "PFX:OUT:" + expected, "PFX:CALLER:1"], definition)
            XCTAssertThrowsError(try trace(definition + #"\let\Copy\Bound\protected\global\Copy="# + value)) {
                XCTAssertTrue(String(describing: $0).contains("Expected a macro definition"))
            }
        }
    }

    func testBoundFontSelectionsConsumeThePrefixBeforeTheNextAssignment() throws {
        for (selector, name) in [("font", "cmr10"), ("jfont", "min10"), ("tfont", "tmin10")] {
            let font = #"\"# + selector + #"\Bound="# + name + " at 12pt "
            let body = font + #"\let\Copy\Bound{{\afterassignment\Observe\global\Copy\count170=2 }}"#
                + #"\typeout{PFX:OUT:\the\count170}\typeout{PFX:FONT:\fontname\"# + selector + "}"
            XCTAssertEqual(try trace(body, profile: .pTeX),
                           ["PFX:HOOK:1", "PFX:OUT:1", "PFX:FONT:" + name + " at 12.0pt"], font)
            XCTAssertThrowsError(try trace(font + #"\global\long\Bound"#, profile: .pTeX)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid prefix before a font selection"))
            }
        }
    }

    func testRunningHeadRejectsEffectiveGlobalBeforeScanningTheRegisterValue() throws {
        for implicitGlobal in [false, true] {
            let job = EngineJob(project: .memory([:]))
            job.isPackingRunningHead = true
            let token = job.controlToken("counter")
            job.assign(token.symbol, .countRegister(171), global: false)
            if implicitGlobal { job.state.globalDefinitions = 1 }
            else { job.assignmentPrefixes.insert(.global) }
            job.afterAssignmentToken = job.controlToken("callback")
            try job.push([job.controlToken("unread")])
            XCTAssertThrowsError(try job.execute(token)) { error in
                XCTAssertTrue(String(describing: error).contains("global assignment inside a running head"))
            }
            XCTAssertEqual(job.afterAssignmentToken?.symbol, .control("callback"))
            XCTAssertEqual(try job.raw()?.symbol, .control("unread"))
        }
    }

    func testCharacterConstantsCannotTakeAnAssignmentPrefix() throws {
        for definition in [#"\chardef\letter=32 "#, #"\kchardef\letter="C6FC "#] {
            XCTAssertThrowsError(try trace(definition + #"\global\letter"#, profile: .pTeX)) {
                XCTAssertTrue(String(describing: $0).contains("Invalid prefix before a character"))
            }
        }
    }

    func testSpecializedScannersKeepTheirAssignmentBoundaries() throws {
        let assign = #"\afterassignment\Observe\global\tabskip=0pt \count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
        for body in [#"\noindent $x"# + assign + #"y$\par"#,
                     #"\setbox2=\vbox{"# + assign + "}",
                     #"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + assign + #"}B\cr}}"#] {
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], body)
        }
        XCTAssertThrowsError(try trace(#"\long\global\count170=4 "#)) {
            XCTAssertTrue(String(describing: $0).contains("Expected a macro definition"))
        }
        XCTAssertThrowsError(try trace(#"\global\typeout{PFX:BAD}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Invalid assignment after global prefix"))
        }
    }

    func testLoweredAndPhysicalAssignmentsExposeTheNewValueToTheirHook() throws {
        let length = #"""
        \def\watch{\typeout{PFX:SP:\number\parindent}}
        \afterassignment\watch\setlength{\parindent}{3pt}
        \afterassignment\watch\addtolength{\parindent}{1pt}
        \setbox2=\hbox{X}\def\checkwd{\typeout{PFX:WD:\number\wd2}}
        \afterassignment\checkwd\wd2=5pt \count170=2\relax
        """#
        XCTAssertEqual(try trace(length), ["PFX:SP:196608", "PFX:SP:262144", "PFX:WD:327680"])

        for command in [#"\font\TitleFont=cmr10 "#, #"\jfont\TitleFont=min10 "#] {
            let body = #"\def\watch{\ifdefined\TitleFont\typeout{PFX:NEW:\the\count170}\fi}"#
                + #"\afterassignment\watch"# + command + #"\count170=2\relax"#
            XCTAssertEqual(try trace(body, profile: .pTeX), ["PFX:NEW:1"], command)
        }
    }

    func testMathAssignmentsKeepGlueParametersWithDimensionEntries() throws {
        for name in ["baselineskip", "lineskip", "parskip", "topskip"] {
            let body = #"\noindent $x\afterassignment\Observe\"# + name
                + #"=2pt \count170=2\relax\typeout{PFX:NEXT:\the\count170}y$\par"#
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:NEXT:2"], name)
        }
    }

    func testRestrictedScannersDoNotGainUnrelatedCommands() throws {
        XCTAssertThrowsError(try trace(#"\noindent $x\rightskip=2pt y$\par"#))
        let define = #"\newcommand{\BoxName}{A}"#
        XCTAssertEqual(try trace(#"\setbox2=\vbox{"# + define + #"\typeout{PFX:\BoxName}}"#), ["PFX:A"])
        XCTAssertThrowsError(try trace(#"\setbox2=\vbox{\halign{#\cr A\cr\noalign{"# + define + #"}B\cr}}"#))
        XCTAssertThrowsError(try trace(#"\global\pdfpageresources{}"#))
        XCTAssertThrowsError(try trace(#"\global\lpcode\font65=1 "#, profile: .pTeX))
    }

    func testCommandDefinitionsExposeTheFirstStarLookaheadAssignment() throws {
        let watch = #"""
        \def\Watch{\ifx\reserved@d*\typeout{PFX:STAR:\the\count170}\fi
          \ifdefined\Title\typeout{PFX:EXISTS}\else\typeout{PFX:FREE}\fi}
        """#
        for (command, defined) in [
            (#"\newcommand"#, false), (#"\providecommand"#, false), (#"\providecommand"#, true),
            (#"\renewcommand"#, true), (#"\DeclareRobustCommand"#, false)
        ] {
            for star in ["", "*"] {
                let before = defined ? #"\def\Title{old}"# : ""
                let body = before + watch + #"\afterassignment\Watch"# + command + star
                    + #"{\Title}[2][X]{#1#2}\count170=2\relax\Title{Y}"#
                XCTAssertEqual(try trace(body), ["PFX:STAR:1", defined ? "PFX:EXISTS" : "PFX:FREE"], body)
            }
        }
    }

    func testCommandLookaheadKeepsItsInputAndScope() throws {
        let body = #"""
        \let\saved\newcommand\let\newcommand\relax
        \def\Peek#1{\typeout{PFX:NEXT:\string#1}#1}
        \afterassignment\Peek\saved*{\First}{A}
        \def\Again{\typeout{PFX:FIRST:\the\count170}\afterassignment\Observe}
        {\afterassignment\Again\global\saved{\Second}{B}\count170=2\relax}
        \ifdefined\Second\typeout{PFX:LEAK}\fi
        \First
        """#
        XCTAssertEqual(try trace(body), [#"PFX:NEXT:\def"#, "PFX:FIRST:1", "PFX:HOOK:1"])
    }

    func testLookaheadDoesNotReplayTheOriginalCommandAfterItWasRedefined() throws {
        for name in [#"\newcommand"#, #"\renewcommand"#, #"\providecommand"#, #"\DeclareRobustCommand"#] {
            let old = name == #"\renewcommand"# ? #"\def\Title{OLD}"# : ""
            let body = old + #"\let\Saved"# + name + #"""
            \def\Change{\let\Saved\relax\typeout{PFX:HOOK:\the\count170}}
            \afterassignment\Change\Saved*{\Title}[1]{\typeout{PFX:VALUE:#1}}
            \count170=2\relax\Title{OK}
            """#
            XCTAssertEqual(try trace(body), ["PFX:HOOK:1", "PFX:VALUE:OK"], name)
        }
        let old = #"""
        \def\Title{\typeout{PFX:OLD}}\afterassignment\Observe
        \providecommand*{\Title}[1]{\typeout{PFX:BAD}}\count170=2\relax\Title
        """#
        XCTAssertEqual(try trace(old), ["PFX:HOOK:1", "PFX:OLD"])
    }

    func testGlobalPrefixBelongsToTheStarLookaheadEvenWithoutAHook() throws {
        for name in [#"\newcommand"#, #"\renewcommand"#, #"\providecommand"#, #"\DeclareRobustCommand"#] {
            let old = name == #"\renewcommand"# ? #"\def\Title{\typeout{PFX:LOCAL}}"# : ""
            let body = old + #"{\global"# + name + #"{\Title}{\typeout{PFX:LEAK}}}"#
                + #"\ifdefined\Title\Title\else\typeout{PFX:LOCAL}\fi"#
            XCTAssertEqual(try trace(body), ["PFX:LOCAL"], name)
        }
    }

    func testStarAliasSelectsTheSameCommandWithAndWithoutAHook() throws {
        for hook in ["", #"\afterassignment\Observe"#] {
            let body = #"\let\Star=*"# + hook + #"\newcommand\Star{\Title}[1]{\typeout{PFX:VALUE:#1}}\Title{OK}"#
            XCTAssertEqual(try trace(body), hook.isEmpty ? ["PFX:VALUE:OK"] : ["PFX:HOOK:1", "PFX:VALUE:OK"])
        }
    }

    func testCommandDefinitionsStillValidateNamesAndUseTheOptionalArgument() throws {
        for hook in ["", #"\afterassignment\relax"#] {
            XCTAssertThrowsError(try trace(hook + #"\renewcommand{\UndefinedTitle}{x}"#))
            XCTAssertThrowsError(try trace(#"\def\Title{old}"# + hook + #"\newcommand{\Title}{x}"#))
            for name in [#"\newcommand"#, #"\renewcommand"#, #"\providecommand"#, #"\DeclareRobustCommand"#] {
                let old = name == #"\newcommand"# ? "" : #"\def\Title#1{\typeout{PFX:OLD}}"#
                for star in ["", "*"] {
                    let body = old + hook + name + star
                        + #"{\Title}[2][X]{\typeout{PFX:NEW:#1#2}}\Title{Y}"#
                    XCTAssertEqual(try trace(body), name == #"\providecommand"# ? ["PFX:OLD"] : ["PFX:NEW:XY"], body)
                }
            }
        }
    }

    func testHookCanInstallTheNextHook() throws {
        let body = #"""
        \def\first{\typeout{PFX:ONE:\the\count170}\afterassignment\Observe}
        \afterassignment\first\prevdepth=2pt \count170=6\relax
        \count170=2\relax\typeout{PFX:NEXT:\the\count170}
        """#
        XCTAssertEqual(try trace(body), ["PFX:ONE:1", "PFX:HOOK:6", "PFX:NEXT:2"])
    }

    func testBoxAssignmentTokenPrecedesTheBoxBody() throws {
        for command in [#"\hbox"#, #"\vbox"#, #"\vtop"#] {
            let body = #"\def\Take#1{\typeout{PFX:FIRST:#1}}\afterassignment\Take\setbox2="# + command
                + #"{A}\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(body), ["PFX:FIRST:A", "PFX:NEXT:2"], command)
        }
    }

    func testBoxAssignmentPrecedesEveryBoxAndLeavesNewTokensPending() throws {
        for command in [#"\hbox"#, #"\vbox"#, #"\vtop"#] {
            let everyBox = command == #"\hbox"# ? #"\everyhbox"# : #"\everyvbox"#
            let first = #"\def\Take#1{\typeout{PFX:FIRST:#1}}{"# + everyBox
                + #"{B}\afterassignment\Take\setbox2="# + command + "{A}}"
            XCTAssertEqual(try trace(first), ["PFX:FIRST:B"], command)

            let nested = #"\afterassignment\Observe\setbox2="# + command
                + #"{\count170=3\relax\afterassignment\Observe}\count170=2\relax\typeout{PFX:NEXT:\the\count170}"#
            XCTAssertEqual(try trace(nested), ["PFX:HOOK:1", "PFX:HOOK:2", "PFX:NEXT:2"], command)
        }
    }
}
