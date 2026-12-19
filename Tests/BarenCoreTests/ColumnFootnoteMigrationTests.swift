import XCTest
@testable import BarenCore

// Keep the original XCTest identifiers. Run with swift test --filter BottomFloatDepthTests.
extension BottomFloatDepthTests {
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

    func testInsertionPenaltiesSwitchFromPageCostToTheSelectedHoldList() throws {
        // Same line and same candidate cuts. A costly waiting insertion
        // moves the winning break before the line, leaving no hold list.
        for (cost, building, first, next) in [(0, -10_000, 2, 0), (20_000, 30_000, 0, -10_000)] {
            let doc = try compile(#"""
                \makeatletter\let\origmakecol\@makecol\let\probe\insertpenalties
                \def\@makecol{\typeout{PFX:inside=\thepage/\the\probe}\origmakecol}\makeatother
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}%
                \insert\footins{\floatingpenalty\#(cost)\hbox{Y}}%
                \insert\footins{\floatingpenalty\#(cost)\hbox{Y}}B\par
                \topskip=13pt\relax
                \typeout{PFX:before=\thepage/\number\insertpenalties}
                \nobreak\vskip0pt minus18pt\penalty-80\relax\noindent D\par\noindent G\par
                \typeout{PFX:after=\thepage/\number\insertpenalties}
                """#, height: 38, pageSetup: #"\raggedbottom\topskip=10pt\relax"#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                ["PFX:before=1/\(building)", "PFX:inside=1/\(first)", "PFX:after=2/\(next)",
                 "PFX:inside=2/0", "PFX:inside=3/0"])
        }
    }

    func testInsertionPenaltyWritesAreNeverDiscarded() throws {
        for command in [#"\insertpenalties=1"#, #"\global\insertpenalties=0"#,
                        #"\advance\insertpenalties by 1"#] {
            XCTAssertThrowsError(try compile(command + #"\relax A"#)) {
                XCTAssertTrue(String(describing: $0).contains("insertpenalties"), String(describing: $0))
            }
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
                \makeatletter\let\oldcol\@makecol
                \def\@makecol{\typeout{PFX:inside=\thepage/\number\insertpenalties}\oldcol}\makeatother
                \noindent E\par\noindent F\par\penalty0\relax
                \noindent\rule{0pt}{12pt}A\insert\footins{\hbox{X}}%
                \insert\footins{\hbox{Y\write16{PFX:Y=\thepage}}\vskip2pt\relax\#(tail)}B\par
                \topskip=13pt\relax\noindent D\par\typeout{PFX:goal=\number\pagegoal}\noindent G\par
                """#, height: 35, pageSetup: setup)
        }
        let doc = try run("")
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABXY", "DG"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:inside=1/0", "PFX:goal=873816", "PFX:inside=2/0", "PFX:Y=2", "PFX:inside=3/0"])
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
}
