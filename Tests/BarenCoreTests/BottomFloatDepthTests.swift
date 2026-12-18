import XCTest
@testable import BarenCore

final class BottomFloatDepthTests: XCTestCase {
    func compile(_ body: String, profile: BarenEngineProfile = .dvi, builtin: Bool = false,
                 height: Int = 144,
                 pageSetup: String = #"\flushbottom\makeatletter\def\@texttop{\vskip4pt plus1fill}\makeatother"#) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \oddsidemargin=62pt\evensidemargin=62pt\topmargin=16pt
        \headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt\onecolumn\raggedbottom
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let input = #"""
        \documentclass{probe}\pagestyle{empty}\textwidth=180pt\textheight=\#(height)pt\parskip=0pt\parindent=0pt
        \skip\footins=8pt plus2pt minus1pt \dimen\footins=85pt \count\footins=1000
        \floatsep=6pt plus1pt minus1pt \textfloatsep=10pt plus2pt minus1pt \intextsep=8pt plus1pt minus1pt
        \def\footnoterule{\kern-3pt\hrule width22pt height1pt\kern2pt}
        \#(pageSetup)
        \begin{document}
        \#(body)
        \end{document}
        """#
        let files = builtin
            ? ["main.tex": input.replacingOccurrences(of: #"\documentclass{probe}"#,
                with: #"\documentclass{baren}\makeatletter "# + initial + #"\makeatother "#)]
            : ["main.tex": input, "probe.cls": initial]
        return try Baren.compileProject(entry: "main.tex", files: files,
            maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
    }

    func testFirstHereFloatKeepsTopskipFlexEvenWhenItsNaturalGapIsZero() throws {
        let here = #"\begin{figure}[h]\noindent X\end{figure}"#
        let later = #"\begin{figure}[p]\noindent X\end{figure}"#
        let read = #"\typeout{PFX:S=\number\pageshrink}"#
        // \intextsep contributes 1pt shrink after X, and before it only
        // when another box already supplied the top glue. A deferred
        // float contributes nothing until the first line arrives.
        for (prefix, figure, first, next) in [("", here, 4, 4), (#"\hbox{K}"#, here, 5, 5),
                                               (#"\mark{R}"#, here, 4, 4), (#"\vspace*{0pt}"#, here, 5, 5),
                                               (#"\vspace{5pt minus7pt}"#, here, 4, 4), ("", later, 0, 3)] {
            let doc = try compile(prefix + figure + read + #"\noindent A\par"# + read,
                pageSetup: #"\raggedbottom\topskip=10pt plus2pt minus3pt\relax"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:S=") },
                           ["PFX:S=\(first * 65_536)", "PFX:S=\(next * 65_536)"], prefix + figure)
        }
        let noGap = try compile(here + read + #"\noindent A\par"#,
            pageSetup: #"\raggedbottom\topskip=4pt minus6pt\relax"#)
        XCTAssertEqual(noGap.messages.filter { $0.hasPrefix("PFX:S=") }, ["PFX:S=458752"])
    }

    func testFirstHereFloatSharesStretchWithItsSeparators() throws {
        let body = #"""
            \begin{figure}[h]\noindent X\end{figure}
            \noindent A\par\penalty-10000\relax\noindent Z\par
            """#
        // Reference DVI. The bottom line is fixed, but a first-order
        // stretch at the top absorbs all space above the figure.
        for (stretch, y) in [("2pt", 11_399_114), ("1fil", 12_666_143)] {
            let doc = try compile(body, height: 88, pageSetup:
                #"\flushbottom\topskip=10pt plus\#(stretch) minus3pt\relax"#)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text).joined(), "XA")
            XCTAssertEqual(page.runs.map(\.ySP), [Int64(y), 13_976_863], stretch)
        }
        XCTAssertThrowsError(try compile(body, pageSetup: #"\topskip=10pt minus1fil\relax"#)) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage"), "\($0)")
        }
    }

    func testMarkAfterInlineFigureRestoresBreakBeforeFollowingSkip() throws {
        let body = #"""
            \noindent Q\write16{PFX:Q=\thepage}\par
            \noindent A\begin{figure}[h]\noindent X\write16{PFX:FIG=\thepage}\end{figure}\mark{R}B\par
            \vskip7pt plus1pt minus2pt\relax
            \noindent A\par\typeout{PFX:line=\thepage/\number\pagetotal/\number\pageshrink}
            \noindent D\par\noindent E\par
            """#
        let doc = try compile(body, height: 42, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["QABX", "ADE"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:Q=1", "PFX:FIG=1", "PFX:line=2/655360/0"])
    }

    func testAddvspaceAfterAFloatCannotRemoveTheSkipBeforeIt() throws {
        let prefix = #"\noindent Q\par\vskip6pt plus1pt minus.5pt\relax\begin{figure}[t]\noindent X\end{figure}"#
        // The intervening special output leaves a penalty. Both skips
        // survive, even if the second one is smaller than the first.
        for (space, distance) in [(4, 22), (14, 32)] {
            let doc = try compile(prefix + #"\addvspace{\#(space)pt}\noindent A\par"#,
                                  pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text).joined(), "XQA")
            let q = try XCTUnwrap(page.runs.first { $0.text == "Q" })
            let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
            XCTAssertEqual(a.ySP - q.ySP, Int64(distance) * 65_536)
        }
    }

    func testLiveMakecolKeepsTheFormatsFootnoteAndFloatOrder() throws {
        // Actual LaTeX and pLaTeX routines, saved and called by a wrapper.
        let wrapper = #"""
        \makeatletter
        \let\maker\@makecol\def\@makecol{%
          \typeout{PFX:call=\thepage/\number\outputpenalty}%
          \let\savedbottom\@textbottom\maker
          \ifx\savedbottom\@textbottom\else\typeout{PFX:lost-bottom}\fi}
        \makeatother
        """#
        let body = #"""
        \noindent Ag\write16{PFX:A=\thepage}\insert\footins{\hbox{N\write16{PFX:N=\thepage}}}\par
        \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
        \vskip1pt plus2pt minus1pt\noindent By\write16{PFX:B=\thepage}\par
        """#
        let end = #"\noindent Z\write16{PFX:Z=\thepage}\par"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            let japanese = profile.isJapanese
            func checkedColumn(_ input: String, setup: String) throws -> PageDocument {
                let live = try compile(wrapper + input, profile: profile, pageSetup: setup)
                let stock = try compile(input, profile: profile, pageSetup: setup)
                XCTAssertEqual(live.pages.map { $0.runs.map(\.ySP) }, stock.pages.map { $0.runs.map(\.ySP) })
                XCTAssertEqual(live.pages.map { $0.rules.map(\.ySP) }, stock.pages.map { $0.rules.map(\.ySP) })
                XCTAssertEqual(live.messages.filter { $0.hasPrefix("PFX:") && !$0.hasPrefix("PFX:call=") },
                               stock.messages.filter { $0.hasPrefix("PFX:") })
                return live
            }
            let ragged = try checkedColumn(body + #"\penalty-10000 "# + end,
                setup: #"\raggedbottom\makeatletter\def\@texttop{\vskip3pt plus2pt minus1pt}\makeatother"#)
            let first = try XCTUnwrap(ragged.pages.first)
            XCTAssertEqual(first.runs.map(\.ySP), [9_061_663, 9_061_663, 10_095_674, 10_095_674,
                                                 japanese ? 17_646_879 : 11_195_221])
            XCTAssertEqual(first.rules.last?.ySP, japanese ? 17_002_443 : 10_550_785)

            let bottom = #"\begin{figure}[b]\noindent T\write16{PFX:T=\thepage}\par\end{figure}"#
            let doc = try checkedColumn(bottom + body + #"\newpage "# + end, setup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [japanese ? "AgByTN" : "AgByNT", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.suffix(2).map(\.ySP),
                           japanese ? [16_674_171, 17_646_879] : [16_543_099, 17_646_287])
            let writes = japanese ? ["PFX:T=1", "PFX:N=1"] : ["PFX:N=1", "PFX:T=1"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:call=1/-10000", "PFX:A=1", "PFX:B=1"
            ] + writes + ["PFX:call=2/-10000", "PFX:Z=2"])
        }
    }

    func testJapaneseOutputWidthHookRunsOnlyInTheJapaneseFormat() throws {
        let hook = #"""
        \makeatletter\def\pltx@adjust@wd@outputbox{\typeout{PFX:width=\thepage}}\makeatother
        """#
        for profile in [BarenEngineProfile.dvi, .pTeX, .upTeX] {
            let doc = try compile(hook + #"\noindent A\par\newpage\noindent B\par"#, profile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           profile.isJapanese ? ["PFX:width=1", "PFX:width=2"] : [])
        }
        for builtin in [false, true] {
            XCTAssertThrowsError(try compile(hook + (builtin ? "" : #"\twocolumn "#) + #"\noindent A"#,
                                             profile: .pTeX, builtin: builtin)) { error in
                XCTAssertTrue(String(describing: error).contains("pltx@adjust@wd@outputbox"), "\(error)")
            }
        }
    }

    func testRaggedColumnPutsFootnotesOnTheCorrectSideOfTheFill() throws {
        let setup = #"\raggedbottom\makeatletter\def\@texttop{\vskip3pt plus2pt minus1pt}\makeatother"#
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \begin{figure}[t]\noindent T\par\end{figure}
            \noindent Ag\insert\footins{\hbox{N}}\par
            \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
            \vskip1pt plus2pt minus1pt\noindent By\par
            \penalty-10000 \noindent Z\par
            """#, profile: profile, pageSetup: setup)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TAgByN", "Z"])
            XCTAssertEqual(page.runs.map(\.ySP), [8_854_131, 10_164_851, 10_164_851, 11_198_862, 11_198_862,
                                                  profile.isJapanese ? 17_646_879 : 12_298_409])
            XCTAssertEqual(page.rules.map(\.ySP), [10_619_962, profile.isJapanese ? 17_002_443 : 11_653_973])
        }
    }

    func testManualVsizeSelectsTheBreakButDoesNotResizeTheOutputColumn() throws {
        let setup = #"\flushbottom\makeatletter\def\@texttop{\vskip4pt plus1fil}\makeatother"#
        for (end, y) in [(#"\penalty-10000 "#, 17_646_879), (#"\newpage "#, 13_387_039)] {
            let doc = try compile(#"\vsize=40pt\relax\noindent Ag\par"# + end + #"\noindent Z\par"#, pageSetup: setup)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ag", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [Int64(y), Int64(y)], end)
        }
    }

    func testTopFloatWithoutAnyNoteClearsToAFloatPage() throws {
        let doc = try compile(#"""
        \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
        \clearpage\noindent Z\write16{PFX:Z=\thepage}\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "Z"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:T=1", "PFX:Z=2"])
    }

    func testClearpageEjectsTheInsertionInAnOtherwiseEmptyColumn() throws {
        let doc = try compile(#"\insert\footins{\hbox{Ng}}\clearpage\noindent Z\par"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"])
        XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [17_716_056, 17_716_056])
        XCTAssertEqual(doc.pages.first?.rules.map(\.ySP), [17_071_620])
    }

    func testOnlyAnAdmittedBottomFloatResetsTheLiveDepthGlobally() throws {
        for (option, inner, outer) in [("t", 131_072, 327_680), ("b", 0, 0), ("p", 131_072, 327_680)] {
            let doc = try compile(#"""
            \begingroup\maxdepth=2pt
            \begin{figure}[\#(option)]\noindent T\par\end{figure}
            \typeout{PFX:inner=\number\maxdepth}\endgroup
            \typeout{PFX:outer=\number\maxdepth}
            \noindent By\par\newpage
            \typeout{PFX:next=\number\maxdepth}\noindent Z
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:inner=\(inner)", "PFX:outer=\(outer)", "PFX:next=327680"], option)
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.text == "T" }.count, 1, option)
        }
    }

    func testNegativeSeparationCannotMakeAnOversizeFloatFit() throws {
        let setup = #"\raggedbottom\topskip=10pt\relax\textfloatsep=-4pt\intextsep=-4pt\relax"#
        for (option, fit) in [("!h", "QX"), ("!t", "XQ"), ("!b", "QX")] {
            let body = #"""
                \noindent\rule[-2pt]{0pt}{2pt}Q\par
                \begin{figure}[\#(option)]\noindent\rule{0pt}{10pt}X\write16{PFX:X=\thepage}\par\end{figure}
                \clearpage\noindent Z\par
                """#
            // 10pt topskip + 2pt depth + 10pt figure. The 4pt overlap comes later.
            for (height, pages, number) in [(22, ["Q", "X", "Z"], 2), (23, [fit, "Z"], 1)] {
                let doc = try compile(body, height: height, pageSetup: setup)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, "\(option) \(height)")
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:X=") }, ["PFX:X=\(number)"], option)
            }
        }
    }

    func testSecondBottomFigureUsesOnlyTheExistingBottomGap() throws {
        let setup = #"\raggedbottom\topskip=10pt\relax\setcounter{bottomnumber}{2}\renewcommand{\bottomfraction}{.9}"#
        for option in ["b", "tb", "htb", "!tb", "!htbp"] {
            let body = #"""
                \noindent Q\write16{PFX:Q=\thepage}\par
                \begin{figure}[b]\noindent\rule{0pt}{10pt}X\write16{PFX:X=\thepage}\par\end{figure}
                \begin{figure}[\#(option)]\noindent\rule{0pt}{10pt}Y\write16{PFX:Y=\thepage}\par\end{figure}
                \typeout{PFX:post=\thepage/\number\pagegoal}
                \clearpage\noindent Z\par
                """#
            let doc = try compile(body, height: 52, pageSetup: setup)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["QXY", "Z"], option)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:Q=1", "PFX:X=1", "PFX:Y=1", "PFX:post=2/1073741823"], option)
            let short = try compile(body, height: 47, pageSetup: setup)
            XCTAssertEqual(short.pages.map { $0.runs.map(\.text).joined() }, ["QX", "Y", "Z"], option)
        }
    }

    func testSecondBottomFloatIsAdmittedBeforeTheNextReadOrAssignment() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for override in [false, true] {
                let assignment = override ? #"\maxdepth=1pt\relax"# : ""
                let doc = try compile(#"""
                \begin{figure}[b]\noindent F\par\end{figure}
                \maxdepth=3pt
                \begin{figure}[b]\noindent T\par\end{figure}
                \typeout{PFX:pending=\number\maxdepth}
                \noindent A\par\newpage
                \#(assignment)\typeout{PFX:next=\number\maxdepth}
                \noindent Z\par\typeout{PFX:body=\number\maxdepth}
                """#, profile: profile)
                let depth = override ? 65_536 : 0
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               ["PFX:pending=196608", "PFX:next=\(depth)", "PFX:body=\(depth)"])
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AF", "ZT"])
            }
        }
    }

    func testBuiltinClassReadsTheNewColumnDepthBeforeArithmetic() throws {
        let doc = try compile(#"""
        \begin{figure}[b]\noindent F\par\end{figure}
        \maxdepth=3pt
        \begin{figure}[b]\noindent G\par\end{figure}
        \typeout{PFX:pending=\number\maxdepth}
        \noindent Ag\par\newpage
        \advance\maxdepth by 1pt
        \typeout{PFX:advance=\number\dimexpr\maxdepth+2pt\relax}
        \noindent By\par
        """#, builtin: true)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:pending=196608", "PFX:advance=196608"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AgF", "ByG"])
    }

    func testChangedBottomHelperIsNotSilentlySkippedOrAppliedToATopFloat() throws {
        let change = #"\makeatletter\def\@addtobot{\typeout{CHANGED}}\makeatother "#
        XCTAssertThrowsError(try compile(change + #"\begin{figure}[b]F\end{figure}A"#)) { error in
            XCTAssertTrue(String(describing: error).contains("@addtobot"), "\(error)")
        }
        let top = try compile(change + #"\begin{figure}[t]T\end{figure}A"#)
        XCTAssertEqual(top.pages.flatMap(\.runs).map(\.text).joined(), "TA")
    }

    func testHeldPageRefreezesItsMaximumDepthOnlyWhenTheFloatReturnsIt() throws {
        // LaTeX 2024-11-01 PL2 and pLaTeX, 10pt rule with 3pt depth.
        // Observe the returned contributions before newpage runs.
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let checks = [("b", 851_968, 1_569_223), ("t", 786_432, 1_503_687),
                          ("p", 786_432, 1_503_687), ("h", 2_348_372, 3_000_091)]
            for (option, after, line) in checks {
                let doc = try compile(#"""
                \def\report#1{\typeout{PFX:#1=\number\pagetotal}}
                \noindent\vrule width3pt height10pt depth3pt Qg\par
                \maxdepth=1pt\relax\report{held}
                \begin{figure}[\#(option)]\noindent T\par\end{figure}
                \report{post}\maxdepth=5pt\relax
                \noindent By\par\report{line}
                """#, profile: profile)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               ["PFX:held=655360", "PFX:post=\(after)", "PFX:line=\(line)"], option)
            }
        }
    }

    func testFloatReturnsAllOfTheTrailingSkipBeforeTheNextPageTotalRead() throws {
        for option in ["b", "t"] {
            let doc = try compile(#"""
            \noindent\vrule width3pt height10pt depth3pt Qg\par
            \vskip3pt plus1pt\typeout{PFX:held=\number\pagetotal}
            \begin{figure}[\#(option)]\noindent T\par\end{figure}
            \typeout{PFX:post=\number\pagetotal}
            \noindent B\par
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:held=655360", "PFX:post=1048576"], option)
        }
    }

    func testWithoutFloatsTheSavedLimitStillControlsTheLastFootnote() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \makeatletter\@maxdepth=3pt\makeatother\maxdepth=1pt\relax
            \noindent Ag\insert\footins{\hbox{\vrule width2pt height7pt depth7pt Ng}}\par
            \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
            \vskip1pt plus2pt minus1pt\noindent By\par
            \newpage\noindent Z\par
            """#, profile: profile)
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP),
                           [15_305_789, 15_305_789, 16_339_800, 16_339_800, 17_384_735, 17_384_735])
        }
    }

    func testTheLastFootnoteUsesTheLimitOfItsFinalPackingBox() throws {
        // In pLaTeX the notes are appended after the floats, in a box
        // with the saved limit. LaTeX's top floats rebox the notes
        // once more with the current limit, including a later assignment.
        for profile in [BarenEngineProfile.pTeX, .upTeX, .dvi] {
            let before = profile.isJapanese
                ? #"\begin{figure}[b]\noindent T\par\end{figure}"#
                : #"\noindent Qg\par\begin{figure}[t]\noindent T\par\end{figure}\maxdepth=1pt\relax"#
            let doc = try compile(#"""
            \#(before)
            \noindent Ag\insert\footins{\hbox{\vrule width2pt height7pt depth7pt Ng}}\par
            \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
            \vskip1pt plus2pt minus1pt\noindent By\par
            \newpage\noindent Z\par
            """#, profile: profile)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.text).joined(), profile.isJapanese ? "AgByTNg" : "TQgAgByNg")
            XCTAssertEqual(page.runs.map(\.ySP), profile.isJapanese
                ? [14_268_137, 14_268_137, 15_302_148, 15_302_148, 16_532_767, 17_515_807, 17_515_807]
                : [13_077_565, 14_388_285, 14_388_285, 15_174_717, 15_174_717, 16_208_728, 16_208_728, 17_253_663, 17_253_663])
        }
    }

    func testGlueBeforeNewpageCanRestoreTheLimitBeforeAWaitingKern() throws {
        // With an existing glue, the initial par in newpage has already
        // caused output. A lone kern waits for newpage's own first glue.
        for (tail, y) in [(#"\vskip0pt"#, 10_503_455), (#"\kern0pt"#, 10_441_560),
                          (#"\vskip0pt\kern0pt"#, 10_503_455)] {
            let doc = try compile(#"""
            \noindent Qg\par\kern3pt\maxdepth=1pt\relax
            \vskip4pt plus1pt\noindent Ag\par
            \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
            \vskip1pt plus2pt minus1pt\noindent By\par
            \#(tail)\newpage\noindent Z\par
            """#, height: 35)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["QgAg", "By", "Z"], tail)
            XCTAssertEqual(doc.pages.dropFirst().first?.runs.map(\.ySP), [Int64(y), Int64(y)], tail)
        }
    }

    func testNewpageUsesDepthFromBeforeTheEarlierBreakRestoresTheRegister() throws {
        // LaTeX 2024-11-01 PL2. The glue of newpage forces the preceding
        // column out before the final line reaches the next page.
        for (height, expected) in [(35, 10_376_024), (62, 12_145_496)] {
            let figure = height == 62 ? #"\begin{figure}[h]\noindent T\par\end{figure}"# : ""
            for limit in [0, 1, 5] {
                let doc = try compile(#"""
                \noindent Qg\par\kern3pt\maxdepth=\#(limit)pt\relax
                \#(figure)\vskip4pt plus1pt
                \noindent Ag\par
                \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
                \vskip1pt plus2pt minus1pt\noindent By\par
                \typeout{PFX:before=\number\maxdepth}\newpage
                \typeout{PFX:after=\number\maxdepth}\noindent Z\par
                """#, height: height)
                let first = height == 62 ? "QgTAg" : "QgAg"
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [first, "By", "Z"])
                let y = Int64(expected + min(limit * 65_536, 127_431))
                XCTAssertEqual(doc.pages.dropFirst().first?.runs.map(\.ySP), [y, y])
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               ["PFX:before=\(limit * 65_536)", "PFX:after=327680"])
            }
        }
    }

    // LaTeX 2024-11-01 PL2. The fill at the top exposes the depth
    // cancelled by \newpage independently of the float and note positions.
    func testNewpageUsesTheCurrentDepthWithOrWithoutAFootnote() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for withNote in [false, true] {
                for override in [false, true] {
                    let note = withNote ? #"\insert\footins{\hbox{N}}"# : ""
                    let assignment = override ? #"\maxdepth=1pt\relax"# : ""
                    let doc = try compile(#"""
                    \begin{figure}[b]\noindent T\par\end{figure}
                    \#(assignment)\noindent Ag\#(note)\par
                    \vskip5pt plus3pt minus2pt\hrule height1pt width23pt
                    \vskip1pt plus2pt minus1pt\noindent By\par
                    \newpage\noindent Z\par
                    """#, profile: profile)
                    XCTAssertEqual(doc.pages.count, 2)
                    let first = try XCTUnwrap(doc.pages.first)
                    let delta: Int64 = override ? 65_536 : 0
                    let a: Int64 = (withNote ? 14_410_133 : 15_382_249) + delta
                    let b: Int64 = (withNote ? 15_444_144 : 16_416_260) + delta
                    let suffix: [Int64] = !withNote ? [17_646_879]
                        : profile == .pTeX ? [16_674_763, 17_646_879] : [16_543_691, 17_646_879]
                    XCTAssertEqual(first.runs.map(\.text).joined(),
                                   !withNote ? "AgByT" : profile == .pTeX ? "AgByTN" : "AgByNT")
                    XCTAssertEqual(first.runs.map(\.ySP), [a, a, b, b] + suffix)
                }
            }
        }
    }
}
