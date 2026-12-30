import XCTest
@testable import BarenCore

final class PTeXTests: XCTestCase {
    private func compile(_ source: String, cls: String = "") throws -> PageDocument {
        try Baren.compile(entry: "paper.tex", files: ["paper.tex": source, "probe.cls": cls],
                          fontProfile: .computerModern, engineProfile: .pTeX)
    }

    func testColumnCountAndMixedSpacingFollowTheSelectedFormat() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \textwidth=240pt \columnsep=20pt \parindent=0pt
        \begin{document}
        \typeout{INITIAL=\the\col@number,\number\xkanjiskip}
        \twocolumn[{\typeout{TITLE=\the\col@number,\number\hsize}T\par}]
        \typeout{TWO=\the\col@number,\number\columnwidth}
        \noindent 日A本B\par
        \newpage
        \noindent 日$x$本\par
        \onecolumn
        \typeout{ONE=\the\col@number,\number\columnwidth}
        \noindent 本\par
        \end{document}
        """#
        for (engine, gap) in [(BarenEngineProfile.pTeX, Int64(157649)), (.upTeX, 157650)] {
            let doc = try Baren.compile(entry: "paper.tex", files: ["paper.tex": source, "probe.cls": ""],
                                        fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(doc.messages, ["INITIAL=1,\(gap)", "TITLE=1,15728640",
                                          "TWO=2,7208960", "ONE=1,15728640"])
            XCTAssertEqual(doc.pages.count, 2)
            let runs = try XCTUnwrap(doc.pages.first).runs.filter { $0.role != "footer" }
            XCTAssertEqual(runs.map(\.text).joined(), "T日A本B日x本")
            for (start, finish) in zip(runs, runs.dropFirst()) where start.text == "日" || finish.text == "本" {
                XCTAssertEqual(finish.xSP - start.xSP - start.advanceSP, gap)
            }
        }
    }

    func testClassSelectsColumnsAfterInstallingTheActiveFormat() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \begin{document}
        \typeout{BODY=\the\col@number}
        A\end{document}
        """#
        for engine in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: [
                "main.tex": source, "probe.cls": #"\twocolumn\typeout{CLASS=\the\col@number}"#
            ], fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(doc.messages, ["CLASS=2", "BODY=2"], engine.rawValue)
        }
    }

    func testColumnSwitchRespectsAClassCountAliasAndRejectsANonRegister() throws {
        // \col@number is assigned locally. The similarly named \@colnum
        // is a global float limit, reloaded by \@floatplacement.
        let source = #"""
        \documentclass{probe}\makeatletter
        \countdef\col@number=242 \count242=19 \@colnum=7
        \begin{document}
        \typeout{START=\the\count242,\the\@colnum}
        {\twocolumn\typeout{INSIDE=\the\count242,\the\@colnum}}
        \typeout{COLS=\the\count242,\the\@colnum}
        \noindent 日\par\end{document}
        """#
        for engine in [BarenEngineProfile.standard, .dvi, .pdfTeX, .pTeX, .upTeX] {
            let body = engine.isJapanese ? source : source.replacingOccurrences(of: "日", with: "A")
            let doc = try Baren.compile(entry: "paper.tex", files: ["paper.tex": body, "probe.cls": ""],
                                        fontProfile: .computerModern, engineProfile: engine)
            XCTAssertEqual(doc.messages, ["START=19,3", "INSIDE=2,3", "COLS=19,3"], engine.rawValue)
        }
        XCTAssertThrowsError(try compile(#"\documentclass{probe}\makeatletter\def\col@number{X}\twocolumn\begin{document}A\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("col@number count register"))
        }
    }

    private func outputWithGridSize(_ engine: BarenEngineProfile, change: String = "",
                                    setup: String = #"\newskip\normalbaselineskip"#,
                                    size: String = #"{12\gridunit}"#) throws -> EngineJob {
        let cls = #"""
        \newdimen\gridunit \gridunit=.8pt
        \#(setup)
        \def\normalsize{\@setfontsize\normalsize\#(size){19H}%
          \kanjiskip\z@\@plus.12zw\@minus.03zw
          \abovedisplayskip8\p@\@plus2\p@\@minus3\p@
          \abovedisplayshortskip\z@\@plus1.5\p@
          \belowdisplayshortskip4\p@\@minus1\p@
          \belowdisplayskip\abovedisplayskip\let\@listi\@listI}
        \normalsize\pagestyle{empty}
        """#
        let files = ["probe.cls": cls, "main.tex": #"""
        \documentclass{probe}\makeatletter
        \begin{document}\#(change)本文\end{document}
        """#]
        let job = EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern,
                            engineProfile: engine)
        _ = try job.run("main.tex")
        try job.validateStandardOutputFonts()
        return job
    }

    func testJapaneseClassMeasuresAndItsOwnNormalBaselineAreValidated() throws {
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let job = try outputWithGridSize(engine)
            XCTAssertEqual(job.standardOutputFontSnapshot?.requestSP, 629148)
            let register = try XCTUnwrap(job.standardOutputFontSnapshot?.normalBaselineRegister)
            XCTAssertGreaterThan(register, 48)
            XCTAssertEqual(job.glue(.numbered(register)).widthSP, texDimension("19H", japaneseUnits: true))
        }
    }

    func testJapaneseClassSelectorWithBothGluesAndKernelSize() throws {
        let selector = #"""
        \def\@setfontsize#1#2#3{\@nomath#1%
          \ifx\protect\@typeset@protect\let\@currsize#1\fi
          \fontsize{#2}{#3}\selectfont
          \kanjiskip=0zw \@plus .12zw \@minus .03zw
          \xkanjiskip=.22em \@plus .08em \@minus .04em}
        """#
        for engine in [BarenEngineProfile.pTeX, .upTeX] {
            let job = try outputWithGridSize(engine, setup: selector, size: #"\@ixpt"#)
            XCTAssertEqual(job.standardOutputFontSnapshot?.requestSP, 9 * 65536)
            let fields = #"""
            \edef\desired{\the\kanjiskip/\the\xkanjiskip}
            \kanjiskip=5pt \xkanjiskip=0pt
            \def\observe#1{\edef\actual{\the\kanjiskip/\the\xkanjiskip}%
              \ifx\actual\desired\typeout{FIELD=#1}\fi}
            \def\ps@probe{\def\@oddhead{\observe{H}\hfil}\def\@oddfoot{\observe{F}和A\hfil}}
            \pagestyle{probe}
            """#
            let live = try outputWithGridSize(engine, change: fields, setup: selector, size: #"\@ixpt"#)
            XCTAssertEqual(live.messages.filter { $0.hasPrefix("FIELD=") }, ["FIELD=H", "FIELD=F"])
        }
        for change in [#"\global\let\@ixpt\relax"#, #"\global\let\xkanjiskip\kanjiskip"#,
                       selector.replacingOccurrences(of: ".08em", with: "1.5em"),
                       selector.replacingOccurrences(of: ".04em", with: #".04em\message{side effect}"#),
                       selector.replacingOccurrences(of: ".12zw", with: ".12z w")] {
            XCTAssertThrowsError(try outputWithGridSize(.pTeX, change: change, setup: selector, size: #"\@ixpt"#), change)
        }
    }

    func testJapaneseClassGridDoesNotPermitChangesOrUnvalidatedSizeCode() throws {
        for change in [#"\global\gridunit=1pt"#, #"\global\let\kanjiskip\xkanjiskip"#,
                       #"\global\let\@plus\relax"#, #"\global\skipdef\normalbaselineskip=45"#,
                       #"\global\skipdef\normalbaselineskip=12"#,
                       #"\g@addto@macro\normalsize{\message{extra}}"#] {
            XCTAssertThrowsError(try outputWithGridSize(.pTeX, change: change), change)
        }
        XCTAssertThrowsError(try outputWithGridSize(.upTeX, setup: #"\skipdef\normalbaselineskip=45"#))
    }

    func testLiveJapaneseHeadsCannotMutateTheBaselineOrKanjiGlueBeforeTheFoot() throws {
        for command in [#"\global\normalbaselineskip=30pt"#, #"\global\kanjiskip=1pt"#, #"\global\xkanjiskip=1pt"#] {
            let style = #"""
            \twocolumn
            \def\ps@journal{\def\@oddhead{\#(command)\hfil}%
              \def\@oddfoot{\the\kanjiskip\hfil\the\normalbaselineskip}}
            \pagestyle{journal}
            """#
            XCTAssertThrowsError(try outputWithGridSize(.pTeX, change: style), command) {
                XCTAssertTrue(String(describing: $0).contains("running-page reset"), String(describing: $0))
            }
        }
    }

    func testFormatUsesEUCInternalValuesAndKeepsJISFontSlots() throws {
        let doc = try compile(#"""
        \documentclass{probe}\makeatletter
        \begin{document}
        \typeout{\pfmtversion/\k@encoding/\ct@encoding/\fontname\jfont/\fontname\tfont}
        \typeout{\number`日/\number\jis"467C/\number\kuten"265C/\number\euc"C6FC/\number\sjis"93FA/\number\ucs"65E5}
        \typeout{\number\toucs`日/\number\tojis`日/\the\kansujichar1}
        \noindent 日\char\jis"467C{\bfseries 日}
        \end{document}
        """#)
        XCTAssertTrue(doc.messages.contains("2023-02-14/JY1/JT1/min10/tmin10"))
        XCTAssertTrue(doc.messages.contains("50940/50940/50940/50940/50940/50940"))
        XCTAssertTrue(doc.messages.contains("26085/18044/45292"))
        let japanese = doc.pages.flatMap(\.runs).filter { $0.japaneseFont != nil }
        XCTAssertEqual(japanese.map(\.text), ["日","日","日"])
        XCTAssertEqual(japanese.map(\.japaneseFont), ["min10","min10","goth10"])
        XCTAssertEqual(japanese.map(\.japaneseDVICharacter), [18044,18044,18044])
        XCTAssertEqual(japanese.map(\.advanceSP), [630598,630598,630598])
        XCTAssertEqual(japanese.map(\.outlineSizeSP), [630598,630598,630598])
    }

    func testGroupedCategoriesAddressAnEUCRowAndNumeralsStoreEUC() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \def\rows{\typeout{\the\kcatcode`日/\the\kcatcode`本/\the\kcatcode`あ/\the\kcatcode`、}}
        \rows{\kcatcode`日=18 \rows}\rows
        {\kansujichar1=\jis"467C \typeout{\the\kansujichar1/\kansuji1}}
        \typeout{\the\kansujichar1/\kansuji1}
        \begin{document}A\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["16/16/17/18","18/16/17/18","16/16/17/18","50940/日","45292/一"])
    }

    func testPTeXUnicodeAliasesAndUnassignedButValidJISPositions() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \typeout{\number\toucs`〜/\number\toucs`‖/\number\toucs`−}
        \typeout{\number\jis"7521/\number\tojis\jis"7521/\number\toucs\jis"7521}
        \typeout{\the\postbreakpenalty`“/\the\prebreakpenalty`”/\the\prebreakpenalty`ゝ}
        \begin{document}A\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["65374/8741/65293","62881/29985/-1","5000/5000/0"])
        XCTAssertThrowsError(try compile(#"\documentclass{probe}\begin{document}😀\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("U+1F600"))
        }
    }

    func testJISClassRuleAndDefaultOpticalDesignUseDifferentWidthsAndMovements() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \begin{document}
        {\fontsize{7}{8}\selectfont\typeout{\fontname\jfont/\fontname\tfont}\noindent 「日」\par}
        \end{document}
        """#, cls: #"\DeclareFontShape{JY1}{mc}{m}{n}{<->s*[0.95]jis}{}"#)
        XCTAssertTrue(doc.messages.contains("jis at 6.64998pt/tmin7"), "\(doc.messages)")
        let runs = doc.pages.flatMap(\.runs).filter { $0.japaneseFont == "jis" }
        XCTAssertEqual(runs.map(\.text), ["「","日","」"])
        XCTAssertEqual(runs.map(\.japaneseDVICharacter), [0x2156,0x467c,0x2157])
        XCTAssertLessThan(try XCTUnwrap(runs.first?.inkOffsetSP), 0)
        XCTAssertEqual(runs[1].inkOffsetSP, 0)
    }
    func testJapaneseCharacterConstantRunsEveryParOnceInTheMainList() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \kchardef\first=`日\relax
        \begin{document}
        \everypar{\message{START}}\first 本\par
        \end{document}
        """#)
        XCTAssertEqual(doc.messages, ["START"])
        let japanese = doc.pages.flatMap(\.runs).filter { $0.japaneseFont != nil }
        XCTAssertEqual(japanese.map(\.japaneseDVICharacter), [18044, 19292])
    }

    func testJapaneseCharacterConstantsAndAliasesStartPackedParagraphs() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \kchardef\first=`日\relax\let\second=日
        \begin{document}
        \setbox0=\vbox{\everypar{\message{START}}\first 本\par\second 本\par}
        \box0
        \end{document}
        """#)
        XCTAssertEqual(doc.messages, ["START", "START"])
        let japanese = doc.pages.flatMap(\.runs).filter { $0.japaneseFont != nil }
        XCTAssertEqual(japanese.map(\.japaneseDVICharacter), [18044, 19292, 18044, 19292])
    }

    func testJapaneseCharactersFromMeaningAndStringKeepTheirEUCValue() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \def\report#1{\typeout{\number`#1/\meaning#1}}
        \expandafter\report\string 日
        \def\last#1 #2 #3\relax{\report#3}\expandafter\last\meaning 日\relax
        \kchardef\daychar=`日
        \typeout{\meaning\daychar/\number\daychar/\the\daychar}
        \begin{document}\noindent\daychar\kchar`日\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["50940/kanji character 日","50940/kanji character 日",#"\kchar"C6FC/50940/50940"#])
        let japanese = doc.pages.flatMap(\.runs).filter { $0.japaneseFont != nil }
        XCTAssertEqual(japanese.map(\.japaneseDVICharacter), [18044,18044])
        let shifted = japanese[0].offset(byX: 123, y: 456)
        XCTAssertEqual(shifted.japaneseDVICharacter, 18044)
        XCTAssertEqual(shifted.outlineSizeSP, 630598)
    }

    func testQuarterMillimetreUnitsApplyToNFSSAndDimensionScanners() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \makeatletter
        \dimen0=1Q\relax\typeout{q=\number\dimen0}
        \dimen0=21trueH\relax\typeout{h=\number\dimen0}
        \fontsize{13.5Q}{21H}\selectfont\typeout{size=\f@size/\number\baselineskip}
        \begin{document}A\end{document}
        """#)
        XCTAssertEqual(doc.messages.prefix(2), ["q=46616","h=978956"])
        XCTAssertTrue(doc.messages.contains(where: { $0.hasPrefix("size=") && $0.hasSuffix("/978956") }))
        XCTAssertNil(texDimension("1h", japaneseUnits: true))
        XCTAssertNil(texDimension("1Q"))
    }

    func testISO2022JPRunsInOriginalClassInputsDecodeAtExecution() throws {
        let iso = "\u{1b}$B\u{46}|K\\\u{1b}(B"
        XCTAssertEqual(try PTeXSourceEncoding.decode(iso, path: "jarticle.cls"), "日本")
        XCTAssertThrowsError(try PTeXSourceEncoding.decode("\u{1b}$B!", path: "bad.tex"))
        let doc = try compile("\\documentclass{probe}\\begin{document}" + iso + "\\end{document}")
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.japaneseFont != nil }.map(\.text), ["日","本"])
    }

    func testPTeXFontCharacterConditionalTakesInternalEUCOrNegativeJFMType() throws {
        let doc = try compile(#"""
        \documentclass{probe}
        \def\check#1{\typeout{\iffontchar\jfont#1 Y\else N\fi}}
        \check{-14}\check{-13}\check{65}\check{18044}\check{50940}\check{62881}\check{65535}\check{65536}
        \begin{document}A\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["N","Y","N","N","Y","Y","N","N"])
    }

}
