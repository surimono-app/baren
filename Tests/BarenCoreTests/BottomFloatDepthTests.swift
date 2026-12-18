import XCTest
@testable import BarenCore

final class BottomFloatDepthTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .dvi, builtin: Bool = false,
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

    func testNoteWaitsForTheNextBreakBeforeReadingTheNewTopskip() throws {
        // The line is only 34pt down the page, but the insertion needs
        // more than the remaining 4pt. Its penalty is not a break yet.
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent \rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}B\par
            \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal}
            \topskip=13pt\relax
            \noindent D\par\typeout{PFX:next=\thepage/\number\pagetotal}
            \noindent G\par
            """#, height: 38, pageSetup: #"""
            \raggedbottom\makeatletter\@twosidetrue\makeatother
            \oddsidemargin=20pt\evensidemargin=42pt\topskip=10pt\relax
            """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:before=1/2228224/1518252", "PFX:next=2/1638400", "PFX:X=2"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABX", "DG"])
        let page = try XCTUnwrap(doc.pages.dropFirst().first)
        XCTAssertEqual(page.runs.first?.xSP, 7_488_799)
        XCTAssertEqual(page.runs.map(\.ySP), [9_061_663, 9_061_663, 10_033_779])
        XCTAssertEqual(page.rules.map(\.ySP), [9_389_343])
    }

    func testInsertionsBehindASplitWaitWithoutReservingHeightTwice() throws {
        // A later insertion contributes its floating penalty, not its
        // height. A subsequent skip can save the first insertion only.
        let setup = #"\raggedbottom\topskip=10pt\relax"#
        let cases: [(Bool, Int, String, [String], String)] = [
            (true, 0, "", ["EF", "ABXY", "DG"], "2"),
            (false, 0, "", ["EF", "ABXY", "DG"], "2"),
            (true, 0, #"\nobreak\vskip0pt minus18pt\penalty-80\relax"#, ["EFABX", "DY", "G"], "1"),
            (true, 20_000, #"\nobreak\vskip0pt minus18pt\penalty-80\relax"#, ["EF", "ABDXY", "G"], "2")
        ]
        for (sameLine, cost, tail, pages, first) in cases {
            let second = #"\insert\footins{\floatingpenalty\#(cost)\hbox{Y\write16{PFX:Y=\thepage}}}"#
            let doc = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}\#(sameLine ? second : "")B\par
                \topskip=13pt\relax \#(sameLine ? "" : second)
                \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal}
                \#(tail)\noindent D\par\noindent G\par
                """#, height: 38, pageSetup: setup)
            let example = "sameLine=\(sameLine) cost=\(cost) tail=\(tail)"
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, example)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:before=1/2228224/1518252", "PFX:X=" + first, "PFX:Y=2"], example)
        }
    }

    func testWaitingInsertionLeavesItsMarkWithThePrintedLineInLiveOutput() throws {
        let doc = try compile(#"""
            \makeatletter\let\origmakecol\@makecol
            \def\@makecol{\typeout{PFX:column=\thepage}\origmakecol}\makeatother
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}%
            \insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}B\par
            \topskip=13pt\relax\nobreak\vskip0pt minus18pt\penalty-80\relax
            \noindent D\par\noindent G\par
            """#, height: 38, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EFABX", "DY", "G"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:column=1", "PFX:X=1", "PFX:column=2", "PFX:Y=2", "PFX:column=3"])
    }

    func testCarriedInsertionDiscardsOnlyAnEmptyTrailingSkipAtTheWinningCut() throws {
        let setup = #"\raggedbottom\topskip=10pt\relax"#
        func run(_ tail: String) throws -> PageDocument {
            try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}%
                \insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}\vskip2pt\relax\#(tail)}B\par
                \topskip=13pt\relax\noindent D\par\typeout{PFX:goal=\number\pagegoal}\noindent G\par
                """#, height: 35, pageSetup: setup)
        }
        let doc = try run("")
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DG"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:goal=873816", "PFX:Y=2"])
        XCTAssertEqual(doc.pages.dropFirst().first?.runs.map(\.ySP), [9_061_663, 9_061_663, 10_033_779, 10_481_607])
        for tail in [#"\hbox{Z}"#, #"\write16{PFX:tail=\thepage}"#] {
            XCTAssertThrowsError(try run(tail), tail) {
                XCTAssertTrue(String(describing: $0).contains("splitting or deferral"), String(describing: $0))
            }
        }
    }

    func testLaterInsertionCanBeTheFirstOneThatDoesNotFit() throws {
        let y = #"\insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}"#
        let z = #"\insert\footins{\hbox{Z\write16{PFX:Z=\thepage}}}"#
        let examples = [(48, y, 1_725_784, "ABDXY"), (55, y + z, 1_736_708, "ABDXYZ")]
        for (height, remaining, goal, middle) in examples {
            for inline in [true, false] {
                let doc = try compile(#"""
                    \noindent E\par\noindent F\par\penalty0\relax
                    \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}\#(inline ? remaining : "")B\par
                    \topskip=13pt\relax \#(inline ? "" : remaining)
                    \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal}
                    \noindent D\par\typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal}\noindent G\par
                    """#, height: height, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
                let detail = "height=\(height), inline=\(inline)"
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", middle, "G"], detail)
                let events = ["PFX:before=1/2228224/\(goal)", "PFX:next=2/1638400/\(goal)", "PFX:X=2", "PFX:Y=2"]
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               events + (height == 55 ? ["PFX:Z=2"] : []), detail)
            }
        }
    }

    func testTheNextCallerWaitsBeforeLeavingAnEarlierNoteOnThePage() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}B\par
            \topskip=13pt\relax\noindent H\insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}\par
            \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal}
            \noindent D\par\noindent G\par
            """#, height: 38, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:before=2/1638400/1070424", "PFX:X=2", "PFX:Y=3"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABX", "HY", "DG"])
    }

    func testCarriedCallerRereadsTheClassSkipAfterThePageWasOutput() throws {
        let x = #"\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}"#
        let y = #"\insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}"#
        let cases = [(38, x, 1_518_252, 1_256_108, 0), (48, x + y, 1_725_784, 1_463_640, 0),
                     (38, x, 1_518_252, 1_256_108, 1), (48, x + y, 1_725_784, 1_463_640, 2)]
        for (height, notes, old, new, holding) in cases {
            let doc = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\#(notes)B\par
                \typeout{PFX:start=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \topskip=13pt\relax\skip\footins=12pt minus2pt\relax
                \holdinginserts=\#(holding)\relax
                \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \noindent D\par\typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \holdinginserts=0\relax\noindent G\par
                """#, height: height, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            let events = ["PFX:start=1/2228224/\(old)/65536", "PFX:before=1/2228224/\(old)/65536",
                          "PFX:next=2/1638400/\(new)/131072", "PFX:X=2"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, events + (height == 48 ? ["PFX:Y=2"] : []))
        }
    }

    func testVerticalInsertionPublishesTheGlueOrKernBeforeIt() throws {
        for (gap, shrink) in [(#"\vskip3pt minus2pt"#, 196_608), (#"\kern3pt"#, 65_536)] {
            let doc = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}B\par
                \topskip=13pt\relax\nobreak\#(gap)\relax
                \insert\footins{\hbox{Y}}
                \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \noindent D\par
                \typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \noindent G\par
                """#, height: 43, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DG"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:before=1/2424832/1845932/\(shrink)", "PFX:next=2/1835008/1398104/\(shrink)"], gap)
        }
    }

    func testBreakBetweenInsertionsCanKeepTheLineAndOnlyItsFirstNote() throws {
        for gap in [#"\vskip0pt"#, #"\vskip3pt minus2pt"#] {
            let document = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}B\par
                \topskip=13pt\relax\#(gap)\relax
                \insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}
                \typeout{PFX:before=\thepage/\number\pagegoal}
                \noindent D\par
                \typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal}
                \noindent G\par
                """#, height: 49, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["EFABX", "DGY"])
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:before=1/1791320", "PFX:X=1", "PFX:next=2/851968/2239148", "PFX:Y=2"])
        }
    }

    func testTrailingInsertionStillWaitsBehindASplitAtTheSameBox() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}B\par
            \topskip=13pt\relax\vskip3pt minus2pt\relax
            \insert\footins{\hbox{Y}}\typeout{PFX:second=\number\pagegoal}
            \insert\footins{\hbox{U}}\typeout{PFX:third=\number\pagegoal}
            \noindent D\par\typeout{PFX:next=\thepage/\number\pagegoal}
            \noindent G\par
            """#, height: 49, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EFABX", "DGYU"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:second=1791320", "PFX:third=1791320", "PFX:next=2/1791320"])
    }

    func testNoteAfterTheBreakPrecedesTheFirstBoxOfTheReturnedColumn() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}B\par
            \topskip=13pt\relax\vskip0pt\relax\insert\footins{\hbox{Y}}
            \nointerlineskip\hbox{W}\insert\footins{\hbox{U}}
            \typeout{PFX:third=\thepage/\number\pagetotal/\number\pagegoal}
            \noindent D\par
            \typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal}
            \noindent G\par
            """#, height: 43, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABX", "WYU", "DG"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:third=2/1299796/950276", "PFX:next=3/1638400/1398104"])
    }

    func testNoteOnTheFarSideOfTheCutReadsTheNewClassGlueOnce() throws {
        for (more, goal, shrink) in [(true, 1_845_932, 131_072), (false, 2_501_292, 196_608)] {
            let skip = more ? "14pt plus3pt minus2pt" : "4pt plus1pt minus3pt"
            let doc = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}B\par
                \topskip=13pt\relax\vskip0pt\relax\insert\footins{\hbox{Y}}
                \skip\footins=\#(skip)\relax\noindent D\par
                \typeout{PFX:next=\thepage/\number\pagegoal/\number\pageshrink}
                \noindent G\par
                """#, height: 49, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EFABX", "DGY"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:next=2/\(goal)/\(shrink)"])
        }
    }

    func testWaitingNoteKeepsItsOwnPositionBeyondAnUnbreakableBox() throws {
        for box in [#"\hbox{Z}"#, #"\vbox{\hbox{Z}}"#] {
            let doc = try compile(#"""
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}AB\par
                \topskip=13pt\relax\insert\footins{\hbox{X}}
                \nointerlineskip\#(box)\insert\footins{\hbox{Y}}
                \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal}
                \noindent D\par
                \typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal}
                \noindent G\par
                """#, height: 43, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABZXY", "DG"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:before=1/2676052/1845932", "PFX:next=2/2086228/1398104"], box)
        }
    }

    func testFinishingAnInsertionContributesTheHeldDepthAndTheGapTogether() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule[-2pt]{0pt}{14pt}AB\par
            \topskip=13pt\relax\nobreak\vskip3pt minus2pt\relax
            \typeout{PFX:before=\number\pagetotal/\number\pageshrink}
            \insert\footins{\hbox{X}}
            \typeout{PFX:then=\number\pagetotal/\number\pageshrink}
            \noindent D\par\noindent G\par
            """#, height: 43, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABDX", "G"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:before=2228224/0", "PFX:then=2555904/196608"])
    }

    func testTheFirstVerticalNoteCanWaitForANaturalBreak() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}AB\par
            \topskip=13pt\relax\insert\footins{\hbox{X}}\insert\footins{\hbox{Y}}
            \typeout{PFX:before=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
            \noindent D\par
            \typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
            \noindent G\par
            """#, height: 43, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DG"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:before=1/2228224/1845932/65536", "PFX:next=2/1638400/1398104/65536"])
    }

    func testLargerSkipAfterMovingALineHoldsOnlyTheThirdInsertion() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}%
            \insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}}\insert\footins{\hbox{Z\write16{PFX:Z=\thepage}}}B\par
            \topskip=13pt\relax\skip\footins=12pt minus2pt\relax
            \noindent D\par\typeout{PFX:next=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
            \noindent G\par
            """#, height: 36, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DZ", "G"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:X=2", "PFX:Y=2", "PFX:next=3/851968/1125036/131072", "PFX:Z=3"])
    }

    func testMovedLineChecksClassScalingAndHeightOnReadmission() throws {
        let prefix = #"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}B\par
            """#
        let rejected = "A redefined, scaled or occupied held footnote register is unsupported"
        for (change, reason) in [
            (#"\count\footins=900"#, rejected),
            (#"\dimen\footins=1pt"#, "Footnote insertion requires splitting or deferral to another column")
        ] {
            let body = prefix + change + #"\relax\noindent D\par\noindent G\par"#
            XCTAssertThrowsError(try compile(body, height: 38, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, reason, "\(change) \($0)")
            }
        }
    }

    func testNoteAfterHereFloatCanMoveAcrossItsTrailingBreak() throws {
        let note = #"\insert\footins{\hbox{N\write16{PFX:N=\thepage}}}"#
        let figure = #"\begin{figure}[h]\noindent X\write16{PFX:FIG=\thepage}\end{figure}"#
        for before in [true, false] {
            let document = try compile(#"""
                \noindent Q\par\noindent A\#(before ? note + figure : figure + note)B\par
                \edef\probe{\number\lastnodetype/\number\lastpenalty}
                \typeout{PFX:tail=\probe}
                \vskip7pt plus1pt minus2pt\relax
                \noindent A\par\typeout{PFX:line=\thepage/\number\pagetotal/\number\pagegoal/\number\pageshrink}
                \noindent D\par\noindent E\par
                """#, height: 54, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() },
                           before ? ["QABXN", "ADE"] : ["QABX", "ADEN"])
            let expected = before
                ? ["PFX:tail=13/10000", "PFX:line=1/4183380/2566828/327680", "PFX:FIG=1", "PFX:N=1"]
                : ["PFX:tail=4/0", "PFX:FIG=1", "PFX:line=2/655360/2566828/65536", "PFX:N=2"]
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, expected)
        }
    }

    func testNotesOnBothSidesOfAHereFloatKeepTheCorrectCaller() throws {
        let first = #"\insert\footins{\hbox{N\write16{PFX:N=\thepage}}}"#
        let second = #"\insert\footins{\hbox{O\write16{PFX:O=\thepage}}}"#
        let figure = #"\begin{figure}[h]\noindent X\write16{PFX:FIG=\thepage}\end{figure}"#
        for before in [true, false] {
            let document = try compile(#"""
                \noindent Q\par\noindent A\#(before ? first + figure : figure + first)\#(second)B\par
                \vskip7pt plus1pt minus2pt\relax
                \noindent A\par\noindent D\par\noindent E\par
                """#, height: 54, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() },
                           before ? ["QABXN", "ADEO"] : ["QABX", "ADNO", "E"])
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:FIG=1", before ? "PFX:N=1" : "PFX:N=2", "PFX:O=2"])
        }
    }

    func testAFollowingFloatMayShipTheLineBetweenTwoLiveNotes() throws {
        // LaTeX breaks before the first note, between them, or after
        // both figures. Each figure and note must still write once.
        for (height, pages, messages) in [
            (54, ["QABX", "ZNO", "ADE"], ["C1", "X1", "C2", "Z2", "N2", "O2", "C3"]),
            (61, ["QABXN", "ZADO", "E"], ["C1", "X1", "N1", "C2", "Z2", "O2", "C3"]),
            (82, ["QABXZN", "ADEO"], ["C1", "X1", "Z1", "N1", "C2", "O2"])
        ] {
            let doc = try compile(#"""
                \makeatletter\let\origmakecol\@makecol
                \def\@makecol{\typeout{PFX:C\thepage}\origmakecol}\makeatother
                \noindent Q\par\noindent A%
                \begin{figure}[h]\noindent X\write16{PFX:X\thepage}\end{figure}%
                \insert\footins{\hbox{N\write16{PFX:N\thepage}}}%
                \begin{figure}[h]\noindent Z\write16{PFX:Z\thepage}\end{figure}%
                \insert\footins{\hbox{O\write16{PFX:O\thepage}}}B\par
                \vskip7pt plus1pt minus2pt\relax
                \noindent A\par\noindent D\par\noindent E\par
                """#, height: height, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, "height \(height)")
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           messages.map { "PFX:" + $0 }, "height \(height)")
        }
    }

    func testNoteAfterHereFloatTransfersExactlyOnceInLiveColumnOutput() throws {
        let doc = try compile(#"""
            \makeatletter\let\origmakecol\@makecol
            \def\@makecol{\typeout{PFX:column=\thepage}\origmakecol}\makeatother
            \noindent Q\par\noindent A%
            \begin{figure}[h]\noindent X\write16{PFX:FIG=\thepage}\end{figure}%
            \insert\footins{\hbox{N\write16{PFX:N=\thepage}}}B\par
            \vskip7pt plus1pt minus2pt\relax
            \noindent A\par\noindent D\par\noindent E\par
            """#, height: 54, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["QABX", "ADEN"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:column=1", "PFX:FIG=1", "PFX:column=2", "PFX:N=2"])
    }

    func testCarriedLineNoteAndRuleMoveTogetherToTheEvenPage() throws {
        let doc = try compile(#"""
            \noindent E\par\noindent F\par\penalty0\relax
            \noindent \rule{0pt}{12pt}A\insert\footins{\hbox{X\write16{PFX:X=\thepage}}}B\par
            \noindent D\par\noindent G\par
            """#, height: 38, pageSetup: #"""
            \raggedbottom\makeatletter\@twosidetrue\makeatother
            \oddsidemargin=20pt\evensidemargin=42pt\topskip=10pt\relax
            """#)
        // The two sides differ by 22pt. The note and its rule must follow
        // the shifted text even though the break was before the insertion.
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABDX", "G"])
        let page = try XCTUnwrap(doc.pages.dropFirst().first)
        XCTAssertEqual(doc.pages.map { $0.runs.first?.xSP }, [6_047_007, 7_488_799, 6_047_007])
        XCTAssertEqual(page.runs.last?.xSP, 7_488_799)
        XCTAssertEqual(page.rules.map(\.xSP), [7_488_799])
        XCTAssertEqual(page.rules.map(\.ySP), [10_055_627])
        XCTAssertEqual(page.runs.map(\.ySP), [8_996_127, 8_996_127, 9_782_559, 10_700_063])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:X=") }, ["PFX:X=2"])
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

    func testNewpageWaitsForTheFirstBoxAfterLeadingInsertions() throws {
        // TeX discards the vfil and penalty while the page has only
        // an insertion. The note and its write stay on the first page.
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for command in [#"\newpage"#, #"\newpage\newpage"#, #"\vskip8pt\kern1pt\newpage"#] {
                let doc = try compile(#"""
                \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
                \#(command)\typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal}
                \noindent Z\write16{PFX:Z=\thepage}\par\newpage\noindent V\par
                """#, profile: profile)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ZNg", "V"], command)
                XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [16_674_763, 17_646_879, 17_646_879], command)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                    ["PFX:cut=1/0/8337637", "PFX:Z=1", "PFX:Ng=1"], command)
            }
        }
    }

    func testClearpageAfterDiscardedNewpageStillDeliversTheNoteOnce() throws {
        for command in [#"\clearpage"#, #"\newpage\clearpage"#, #"\cleardoublepage"#] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \#(command)\typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal}
            \noindent Z\write16{PFX:Z=\thepage}\par
            """#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"], command)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:Ng=1", "PFX:cut=2/0/1073741823", "PFX:Z=2"], command)
        }
    }

    func testClearpageWrapsBox255BeforePackingALeadingNote() throws {
        // Read back the nested vbox without consuming the actual box 255.
        // The empty clearpage write precedes topskip and an empty vbox.
        let doc = try compile(#"""
        \makeatletter\newbox\saved\newbox\bodybox
        \let\original\@makecol\def\@makecol{%
          \typeout{PFX:make=\thepage/\number\outputpenalty/\number\pagetotal/\number\pagegoal/\number\pageshrink}%
          \typeout{PFX:box=\number\wd255/\number\ht255/\number\dp255}%
          \setbox\saved=\vbox{\unvcopy255\relax
            \edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:tail=\tail}%
            \unskip\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:under=\tail}%
            \setbox\bodybox=\lastbox\relax
            \typeout{PFX:inner=\number\wd\bodybox/\number\ht\bodybox/\number\dp\bodybox}%
            \ifvbox\bodybox
              \setbox0=\vbox{\unvcopy\bodybox\relax
                \edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:child=\tail}%
                \setbox2=\lastbox\relax\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:top=\tail}%
                \unskip\edef\tail{\number\lastnodetype/\the\lastskip}\typeout{PFX:prefix=\tail}}%
            \fi}%
          \original}\makeatother
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, [[17_716_056, 17_716_056], [17_646_879]])
        XCTAssertEqual(doc.pages.first?.rules.map(\.ySP), [17_071_620])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:make=1/-10001/655360/8337637/65536", "PFX:box=0/8337637/0",
            "PFX:tail=11/0.0pt plus 1.0fil", "PFX:under=2/0.0pt",
            "PFX:inner=0/8337637/0", "PFX:child=2/0.0pt",
            "PFX:top=11/10.0pt", "PFX:prefix=9/0.0pt",
            "PFX:make=2/-10000/655360/9437184/0", "PFX:box=11796480/9437184/0",
            "PFX:tail=11/0.0pt plus 1.0fil", "PFX:under=1/0.0pt", "PFX:inner=11796480/447828/0"
        ])
    }

    func testClearpageSuppliesARealFirstBoxBelowAFullWidthHeading() throws {
        // ltoutput.dtx inserts an empty hbox before ejecting either column.
        // The same insertion with a standalone newpage still waits for text.
        let note = #"\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}"#
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            for right in [false, true] {
                let prefix = #"\twocolumn[H]"# + (right ? #"\noindent A\par\newpage"# : "")
                let clear = right ? #"\cleardoublepage"# : #"\clearpage"#
                let doc = try compile(prefix + note + clear + #"\noindent Z\par"#, profile: profile)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [right ? "HANg" : "HNg", "Z"])
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertEqual(page.runs.suffix(2).map(\.ySP), [17_646_879, 17_646_879])
                XCTAssertEqual(page.rules.first?.xSP, right ? 15_025_439 : 8_799_519)
                XCTAssertEqual(page.rules.first?.ySP, 17_002_443)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:Ng=1"])
            }
            let held = try compile(#"\twocolumn[H]"# + note + #"\newpage\noindent Z\par"#, profile: profile)
            let direct = try compile(#"\twocolumn[H]"# + note + #"\noindent Z\par"#, profile: profile)
            XCTAssertEqual(held.pages.map { $0.runs.map(\.ySP) }, direct.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(held.pages.map { $0.rules.map(\.ySP) }, direct.pages.map { $0.rules.map(\.ySP) })
            XCTAssertEqual(held.pages.map { $0.runs.map(\.text).joined() }, ["HZNg"])
            XCTAssertEqual(held.pages.first?.runs.map(\.ySP), [8_657_523, 16_674_763, 17_646_879, 17_646_879])
        }
    }

    func testHeadingBoxDependsOnVerticalModeAndCurrentTopskip() throws {
        let heading = #"\twocolumn[H]"#
        let note = #"\insert\footins{\hbox{Ng}}"#
        let suffix = #"\clearpage\noindent Z\par"#
        for (skip, end, y) in [
            ("0pt", "", Int64(17_716_056)), ("-1pt", "", 17_716_056),
            ("1sp", "", 17_646_879), ("10pt", #"\vskip288pt\relax"#, 17_646_879),
            ("10pt", #"\noindent"#, 17_716_056)
        ] {
            let doc = try compile(heading + #"\topskip=\#(skip)\relax"# + note + end + suffix)
            XCTAssertEqual(doc.pages.first?.runs.last?.ySP, y, skip + end)
        }
        let lines = #"\noindent A\par\newpage\noindent B\par\newpage"#
        let next = try compile(heading + lines + note + suffix)
        XCTAssertEqual(next.pages.map { $0.runs.map(\.text).joined() }, ["HAB", "Ng", "Z"])
        XCTAssertEqual(next.pages.dropFirst().first?.runs.last?.ySP, 17_716_056)
    }

    func testHeadingClearAlsoPrecedesAColumnSwitch() throws {
        for mode in [#"\onecolumn"#, #"\twocolumn"#, #"\twocolumn[U]"#] {
            let doc = try compile(#"\twocolumn[H]\insert\footins{\hbox{Ng}}"# + mode + #"\noindent Z\par"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HNg", mode.hasSuffix("[U]") ? "UZ" : "Z"])
            XCTAssertEqual(doc.pages.first?.runs.suffix(2).map(\.ySP), [17_646_879, 17_646_879])
        }
    }

    func testCustomOutputCannotSkipAHeldInsertionUnderAHeading() throws {
        XCTAssertThrowsError(try compile(#"""
        \twocolumn[H]\output={\shipout\box255}\holdinginserts=1\relax
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z\par
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("floating material or insertions"), "\(error)")
        }
    }

    func testARealPartnerClosesTheLeftOrRightLeadingInsertion() throws {
        for right in [false, true] {
            let prefix = right ? #"\noindent A\par\newpage"# : ""
            let doc = try compile(#"\twocolumn "# + prefix
                + #"\insert\footins{\hbox{Ng\write16{NOTE=\thepage}}}\clearpage\noindent Z\par"#,
                pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [right ? "ANg" : "Ng", "Z"])
            XCTAssertEqual(doc.pages.first?.rules.first?.xSP, right ? 15_025_439 : 8_799_519)
            XCTAssertEqual(doc.pages.first?.rules.first?.ySP, 17_002_429)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NOTE=") }, ["NOTE=1"])
        }
    }

    func testClearpageChecksTopskipShrinkBeforeItExposesAnEmptyVBox() throws {
        XCTAssertThrowsError(try compile(#"\topskip=10pt minus1fil\insert\footins{\hbox{Ng}}\clearpage"#)) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage"), String(describing: $0))
        }
    }

    func testLeadingNoteDoesNotHideARealBoxOrRule() throws {
        for material in [#"\hbox{}"#, #"\hrule height0pt width0pt"#, #"\vspace*{3pt}"#] {
            let doc = try compile(#"\insert\footins{\hbox{Ng}}"# + material + #"\newpage\noindent Z\par"#,
                                  pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"], material)
        }
        let note = #"\insert\footins{\hbox{Ng}}"#
        let body = #"\noindent Z\par"#
        let initial = try compile(note + body, pageSetup: #"\raggedbottom"#)
        let discarded = try compile(note + #"\vskip8pt\kern1pt\newpage "# + body, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(initial.pages.first?.runs.first?.ySP, 8_865_055)
        XCTAssertEqual(discarded.pages.map { $0.runs.map(\.ySP) }, initial.pages.map { $0.runs.map(\.ySP) })
    }

    func testDeferredFloatAndWrappedPageOutputPreserveTheLeadingFootnote() throws {
        let doc = try compile(#"""
        \makeatletter\let\original\@opcol\def\@opcol{\typeout{PFX:sheet=\thepage}\original}\makeatother
        \begin{figure}[p]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
        \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\newpage\clearpage
        \noindent Z\write16{PFX:Z=\thepage}\par
        """#, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "T", "Z"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:sheet=1", "PFX:Ng=1", "PFX:sheet=2", "PFX:T=2", "PFX:sheet=3", "PFX:Z=3"])
    }

    func testLeadingNoteAtTheEndOrBeforeAColumnSwitchShipsOnlyOnce() throws {
        for builtin in [true, false] {
            let end = try compile(#"\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\newpage"#, builtin: builtin)
            XCTAssertEqual(end.pages.map { $0.runs.map(\.text).joined() }, ["Ng"])
            XCTAssertEqual(end.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:Ng=1"])
        }
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"\insert\footins{\hbox{Ng}}\newpage\twocolumn\noindent Z\par"#, profile: profile)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ng", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [17_716_056, 17_716_056])
        }
    }

    func testCustomClearCannotSilentlyConsumeAnInsertionAsAnEmptyPage() throws {
        XCTAssertThrowsError(try compile(#"""
        \makeatletter\let\oldstart\@startcolumn\def\@startcolumn{\oldstart}\makeatother
        \insert\footins{\hbox{Ng}}\clearpage\noindent Z
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("floating material or insertions"), String(describing: $0))
        }
    }

    func testClearpageKeepsASingleTopFloatAboveTheLeadingNote() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\hbox{F\write16{PFX:F=\thepage}}\end{figure}
            \clearpage\noindent Z\par
            """#, profile: profile)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["FNg", "Z"])
            XCTAssertEqual(doc.pages.first?.runs.map(\.ySP), [8_919_667, 17_650_520, 17_650_520])
            XCTAssertEqual(doc.pages.first?.rules.map(\.ySP), [17_006_084])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:F=1", "PFX:Ng=1"])
        }
    }

    func testClearpageRetainsBothMarginFloatsAndWritesAroundALeadingNote() throws {
        // LaTeX 2024-11-01 PL2. There is no text box on page one.
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \begin{figure}[b]\noindent U\write16{PFX:U=\thepage}\par\end{figure}
            \typeout{PFX:lead=\thepage/\number\pagetotal/\number\pagegoal}
            \clearpage\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile)
            let japanese = profile.isJapanese
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, [japanese ? "TUNg" : "TNgU", "Z"])
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.runs.map(\.ySP), japanese
                           ? [8_919_667, 16_719_667, 17_646_879, 17_646_879]
                           : [8_919_667, 16_547_332, 16_547_332, 17_712_415])
            XCTAssertEqual(page.rules.map(\.ySP), [japanese ? 17_002_443 : 15_902_896])
            let writes = japanese ? ["PFX:U=1", "PFX:Ng=1"] : ["PFX:Ng=1", "PFX:U=1"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:lead=1/0/6131261", "PFX:T=1"] + writes + ["PFX:Z=2"])
        }
    }

    func testReservedColumnGoalSurvivesDiscardedNewpageBeforeTheFirstLine() throws {
        let doc = try compile(#"""
        \begin{figure}[t]\noindent T\par\end{figure}
        \insert\footins{\hbox{Ng}}
        \typeout{PFX:before=\number\pagegoal}
        \newpage\typeout{PFX:after=\number\pagegoal}
        \noindent Z\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:before=7234449", "PFX:after=7234449"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TZNg"])
    }

    func testReinsertedFootnoteReadsItsSkipAtClearAndReservesItOnce() throws {
        let small = #"\skip\footins=2pt plus4pt minus2pt\relax"#
        let big = #"\skip\footins=35pt plus5pt minus4pt\relax"#
        let heading = #"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"#
        let read = #"\typeout{PFX:cut=\number\pagegoal/\number\pageshrink}"#
        let text = #"\holdinginserts=0\relax\noindent Z\par\vskip90pt\noindent E\par"#
        for (actions, goal, pages, noteY) in [
            (big + #"\clearpage"#, "6568165/262144", ["ZNg", "E"], Int64(11_606_643)),
            (#"\clearpage"# + big, "8337637/65536", ["ZENg"], 18_029_171),
            ("{" + big + #"\clearpage}"#, "6568165/262144", ["ZNg", "E"], 9_837_171),
            (small + #"\clearpage"# + big + #"\clearpage"#, "6568165/262144", ["ZNg", "E"], 11_606_643),
            (big + #"\clearpage"# + small + #"\clearpage"#, "8730853/131072", ["ZENg"], 17_646_717)
        ] {
            let doc = try compile(heading + actions + read + text, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=" + goal], actions)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, actions)
            XCTAssertEqual(doc.pages.first?.runs.last?.ySP, noteY, actions)
        }
        let pair = try compile(heading + #"\insert\footins{\hbox{My}}"# + big + #"\clearpage"# + read + text,
                               pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(pair.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=5992906/262144"])
        XCTAssertEqual(pair.pages.map { $0.runs.map(\.text).joined() }, ["ZNgMy", "E"])
    }

    func testHeldInsertionsCheckTheNewClassAndLimitAtReadmission() throws {
        let rejected = "A redefined, scaled or occupied held footnote register is unsupported"
        for (change, reason) in [
            (#"\count\footins=900"#, rejected),
            (#"\dimen\footins=1pt"#, "Footnote insertion requires splitting or deferral to another column"),
            (#"\setbox\footins=\vbox{\hbox{T}}"#, rejected)
        ] {
            let body = #"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"# + change
                + #"\clearpage\holdinginserts=0\relax Z"#
            XCTAssertThrowsError(try compile(body), change) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, reason, "\(change) \($0)")
            }
        }
        let doc = try compile(#"\holdinginserts=1\relax\insert\footins{\hbox{Ng}}"#
            + #"\dimen\footins=2in\clearpage\holdinginserts=0\relax Z"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ZNg"])
    }

    func testHeldInsertionsAndMarksReturnAfterFloatOnlyClear() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\mark{A}
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \write16{PFX:post=\thepage}\mark{B}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \begin{figure}[b]\noindent U\write16{PFX:U=\thepage}\par\end{figure}
            \clearpage\typeout{PFX:one=\thepage/\number\pagegoal/\topmark/\firstmark/\botmark}
            \clearpage\typeout{PFX:two=\thepage/\number\pagegoal/\topmark/\firstmark/\botmark}
            \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["TU", "ZNg"])
            XCTAssertEqual(doc.pages.map { $0.rules.count }, [0, 1])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:T=1", "PFX:U=1", "PFX:one=2/8337637/B/A/B", "PFX:two=2/8337637/B/A/B",
                            "PFX:pre=2", "PFX:post=2", "PFX:Z=2", "PFX:Ng=2"])
        }
    }

    func testHoldingIsReadAtOutputTimeAndDoesNotCreateAnEmptyPage() throws {
        let source = #"""
        \mark{A}\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}\mark{B}
        \holdinginserts=1\relax\clearpage
        \typeout{PFX:cut=\thepage/\number\pagetotal/\number\pagegoal/\topmark/\firstmark/\botmark}
        """#
        let released = try compile(source + #"\holdinginserts=0\relax\noindent Z\par"#)
        XCTAssertEqual(released.pages.map { $0.runs.map(\.text).joined() }, ["ZNg"])
        XCTAssertEqual(released.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:cut=1/0/8337637//A/B", "PFX:Ng=1"])
        let terminal = try compile(#"\write16{PFX:pre=\thepage}"# + source)
        XCTAssertTrue(terminal.pages.isEmpty)
        XCTAssertEqual(terminal.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=1/0/8337637//A/B"])
    }

    func testReleasingMultipleHeldInsertionsPreservesOrderAndReservesOneSkip() throws {
        let doc = try compile(#"""
        \holdinginserts=2\relax\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
        \write16{PFX:post=\thepage}\insert\footins{\hbox{My\write16{PFX:My=\thepage}}}
        \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
        \clearpage\typeout{PFX:cut=\thepage/\number\pagegoal}
        \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
        """#, pageSetup: #"\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "ZNgMy"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:T=1", "PFX:cut=2/7762378", "PFX:post=2", "PFX:Z=2", "PFX:Ng=2", "PFX:My=2"])
    }

    func testHeldMaterialBelongsToTheColumnThatCompletesTheSheet() throws {
        // \@doclearpage fills a lone left column with a real empty
        // right box. A pair already completed by a float needs no partner.
        for (prior, figure, output, released) in [
            (false, false, ["ZNg"], true), (false, true, ["T", "Z"], false),
            (true, false, ["X", "Z"], false), (true, true, ["XT", "ZNg"], true)
        ] {
            let earlier = prior ? #"\noindent X\par\newpage"# : ""
            let top = figure ? #"\begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}"# : ""
            let document = try compile(#"""
            \twocolumn\#(earlier)\holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \#(top)\clearpage\typeout{PFX:cut=\thepage/\number\pagegoal}
            \holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, pageSetup: #"\raggedbottom"#)
            let page = prior || figure ? "2" : "1"
            var writes = figure ? ["PFX:T=1"] : []
            if released {
                writes += ["PFX:cut=\(page)/8337637", "PFX:pre=\(page)", "PFX:Z=\(page)", "PFX:Ng=\(page)"]
            } else {
                writes += ["PFX:pre=1", "PFX:cut=2/1073741823", "PFX:Z=2"]
            }
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, output)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") }, writes)
        }
    }

    func testFullWidthHeadingSuppliesTheFirstBoxEvenWhileHolding() throws {
        for (place, x, y) in [("t", Int64(8_799_519), Int64(9_105_351)), ("p", 15_025_439, 13_376_115)] {
            let doc = try compile(#"""
            \twocolumn[\hbox{H}]\holdinginserts=1\relax
            \write16{PFX:pre=\thepage}\insert\footins{\hbox{Ng}}
            \begin{figure}[\#(place)]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \clearpage\holdinginserts=0\relax\noindent Z\par
            """#, pageSetup: #"\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["HT", "Z"])
            let figure = try XCTUnwrap(doc.pages.first?.runs.last)
            XCTAssertEqual(figure.xSP, x)
            XCTAssertEqual(figure.ySP, y)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           place == "t" ? ["PFX:T=1", "PFX:pre=1"] : ["PFX:pre=1", "PFX:T=1"])
        }
    }

    func testInnerClearAfterHeldRightColumnAdvancesMarksOnAnOddPage() throws {
        let doc = try compile(#"""
        \noindent R\par\clearpage\twocolumn\noindent X\par\newpage
        \holdinginserts=1\relax\mark{A}\insert\footins{\hbox{Ng}}\mark{B}
        \cleardoublepage\typeout{PFX:cut=\thepage/\topmark/\firstmark/\botmark}
        \holdinginserts=0\relax\noindent Z\par
        """#, pageSetup: #"\makeatletter\@twosidetrue\makeatother\raggedbottom"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["R", "X", "Z"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:cut=3/B/B/B"])
    }

    func testHeldVerticalPrefixSurvivesThroughTheFirstRealDestination() throws {
        let doc = try compile(#"""
        \holdinginserts=1\relax\pdfdest name{prefix}xyz\relax
        \insert\footins{\hbox{Ng}}\pdfdest name{after}xyz\relax
        \begin{figure}[t]\noindent T\par\end{figure}
        \clearpage\holdinginserts=0\relax\noindent Z\par
        """#, profile: .pdfTeX)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "ZNg"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["prefix", "after"]])
    }

    func testEmptyVersoConsumesHeldWritesWhileTheNoteIsStillHeld() throws {
        for profile in [BarenEngineProfile.dvi, .pTeX] {
            let doc = try compile(#"""
            \holdinginserts=1\relax\write16{PFX:pre=\thepage}
            \insert\footins{\hbox{Ng\write16{PFX:Ng=\thepage}}}
            \begin{figure}[t]\noindent T\write16{PFX:T=\thepage}\par\end{figure}
            \cleardoublepage\holdinginserts=0\relax\noindent Z\write16{PFX:Z=\thepage}\par
            """#, profile: profile, pageSetup: #"\makeatletter\@twosidetrue\makeatother\raggedbottom"#)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["T", "", "Z"])
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:T=1", "PFX:pre=2", "PFX:Z=3"])
        }
    }

    func testHoldingDoesNotBypassOutputLoopLimit() throws {
        XCTAssertThrowsError(try compile(#"""
        \holdinginserts=1\relax\insert\footins{\hbox{Ng}}
        \deadcycles=0\maxdeadcycles=2\clearpage\clearpage\clearpage Z
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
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
