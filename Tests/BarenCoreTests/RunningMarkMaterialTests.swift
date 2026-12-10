import XCTest
@testable import BarenCore

final class RunningMarkMaterialTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"""
        \documentclass{baren}
        \makeatletter
        \def\ps@headings{\ps@empty\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}
        \makeatother\pagestyle{headings}
        """# + preamble + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    private func heads(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() }
    }

    func testDimensionsAreReadAtShipoutButExplicitTheIsCaptured() throws {
        let late = try compile(#"\markright{A\kern\gap B}\gap=7pt\noindent Body."#,
                               preamble: #"\newdimen\gap\gap=2pt"#)
        let early = try compile(#"\markright{A\kern\the\gap B}\gap=7pt\noindent Body."#,
                                preamble: #"\newdimen\gap\gap=2pt"#)
        let lateX = try XCTUnwrap(late.pages.first?.runs.first { $0.role == "header" && $0.text == "B" }).xSP
        let earlyX = try XCTUnwrap(early.pages.first?.runs.first { $0.role == "header" && $0.text == "B" }).xSP
        XCTAssertEqual(lateX - earlyX, 5 * 65536)
    }

    func testOrdinaryMacroIsCapturedAndProtectedMacroRemainsDeferred() throws {
        let document = try compile(#"\markright{\early\later}\def\early{NEW}\protected\def\later{NEW}\noindent Body."#,
                                   preamble: #"\def\early{OLD}\protected\def\later{OLD}"#)
        XCTAssertEqual(heads(document), ["OLDNEW1"])
    }

    func testFirstEmptyMarkIsKeptAndLastMarkCarriesToFollowingPage() throws {
        let document = try compile(#"\markright{OLD}\noindent A.\newpage\markright{}\markright{NEW}\noindent B.\newpage C."#)
        XCTAssertEqual(heads(document), ["OLD1", "2", "NEW3"])
    }

    func testFontDeclarationsAreLocalToTheShippedMark() throws {
        let document = try compile(#"\markright{A{\normalfont\bfseries B}C}\noindent Body."#)
        let runs = try XCTUnwrap(document.pages.first).runs
        let mark = runs.filter { $0.role == "header" && $0.text != "1" }
        XCTAssertEqual(mark.map(\.text).joined(), "ABC")
        XCTAssertEqual(mark.first?.fontFace, .slanted)
        XCTAssertNotEqual(mark.first(where: { $0.text == "B" })?.fontFace, .slanted)
        XCTAssertEqual(runs.first(where: { $0.role == "body" && $0.text.contains("Body") })?.fontFace, nil)
    }

    func testStoredMarkDoesNotTypesetWhenPageStyleIsEmpty() throws {
        let document = try compile(#"\pagestyle{empty}\markboth{HIDDEN\hskip1em LEFT}{HIDDEN\kern3pt RIGHT}\noindent Body."#)
        XCTAssertEqual(document.pages.count, 1)
        XCTAssertFalse(document.pages[0].runs.contains { $0.text.contains("HIDDEN") })
    }

    func testPrimitivePairedMarkUsesTheSameRunningHeader() throws {
        let primitive = try compile(#"\mark{{LEFT}{A\kern2pt B}}\noindent Body."#)
        let formatted = try compile(#"\markboth{LEFT}{A\kern2pt B}\noindent Body."#)
        XCTAssertEqual(heads(primitive), heads(formatted))
        XCTAssertEqual(primitive.pages[0].runs.map(\.xSP), formatted.pages[0].runs.map(\.xSP))
    }

    func testPrimitivePairedMarksStillSupplyOrdinaryLegacyFooters() throws {
        let document = try compile(#"\mark{{LEFT}{FIRST}}\noindent A.\newpage\noindent B\mark{{LEFT}{SECOND}}.\par"#,
            preamble: #"\makeatletter\def\ps@plain{\let\@oddhead\@empty\let\@evenhead\@empty\def\@oddfoot{\rightmark\hfil Page \thepage}\let\@evenfoot\@oddfoot}\makeatother\pagestyle{plain}"#)
        XCTAssertEqual(document.pages.count, 2)
        for (page, mark) in zip(document.pages, ["FIRST", "SECOND"]) {
            XCTAssertTrue(page.runs.filter { $0.role == "footer" }.map(\.text).joined().contains(mark))
        }
    }

    func testTwoColumnHeaderKeepsFirstColumnMark() throws {
        let document = try compile(#"\markright{FIRST}\noindent A.\newpage\markright{SECOND}\noindent B.\newpage C.\newpage D."#,
                                   preamble: #"\paperwidth=8.5in\paperheight=11in\twocolumn"#)
        XCTAssertEqual(heads(document), ["FIRST1", "SECOND2"])
    }

    func testExecutedGlobalAssignmentsAreRejectedAtShipout() throws {
        for program in [#"\global\advance\headhits1 H"#, #"\gdef\sentinel{NEW}H"#,
                        #"{\globaldefs=1\advance\headhits1 H}"#] {
            XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
                preamble: #"\newcount\headhits\protected\def\changing{"# + program + "}")) {
                XCTAssertTrue(String(describing: $0).contains("A global assignment inside a running head is unsupported"))
            }
        }
    }

    func testHookCodeIsRejectedRatherThanOmitted() throws {
        for registration in [#"\AddToHook{headprobe}{Q}"#, #"\AddToHookNext{headprobe}{Q}"#] {
            XCTAssertThrowsError(try compile(#"\markright{\hooked}\noindent Body."#,
                preamble: #"\NewHook{headprobe}"# + registration
                    + #"\protected\def\hooked{\UseHook{headprobe}H}"#)) {
                XCTAssertTrue(String(describing: $0).contains("An effectful hook inside a running head is unsupported: headprobe"))
            }
        }
    }

    func testLocalEffectsEmptyHooksAndSkippedBranchesRemainAvailable() throws {
        let document = try compile(#"\markright{\bounded}\noindent Body."#,
            preamble: #"""
            \newcount\headhits\NewHook{emptyhead}\NewHook{deadhead}\AddToHook{deadhead}{BAD}
            \protected\def\bounded{{\globaldefs=-1\global\advance\headhits1 \ifnum\headhits=1 H\else BAD\fi}%
              \iffalse\global\advance\headhits9 \UseHook{deadhead}\fi
              \UseHook{emptyhead}\UseHook{missinghead}\kern2pt K}
            """#)
        XCTAssertEqual(heads(document), ["HK1"])
    }

    func testHookRegistrationAndPersistentFontParametersAreRejected() throws {
        for program in [#"\AddToHook{headprobe}{Q}H"#, #"\fontdimen2\font=8pt H"#] {
            XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
                preamble: #"\NewHook{headprobe}\protected\def\changing{"# + program + "}")) {
                XCTAssertTrue(String(describing: $0).contains("An unclassified or persistent command inside a running head is unsupported"))
            }
        }
    }

    func testUnclassifiedAdaptersCannotMutateIsolatedOutputState() throws {
        let programs = [#"\pagenumbering{roman}H"#, #"\nofiles H"#, #"\MakeRobust\sentinel H"#,
                        #"\newlabel{probe}{{42}{1}}H"#, #"\ref{probe}H"#,
                        #"\DeclareFixedFont\savedface{OT1}{cmr}{m}{n}{10}H"#]
        for program in programs {
            XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
                preamble: #"\def\sentinel{OLD}\protected\def\changing{"# + program + "}")) {
                XCTAssertTrue(String(describing: $0).contains("inside a running head is unsupported"), String(describing: $0))
            }
        }
    }

    func testImmediateIOIsRejectedInHorizontalAndVerticalHeadBoxes() throws {
        for program in [#"\immediate\write16{LOST}H"#, #"\vbox{\immediate\openout3=lost.txt\hbox{H}}"#,
                        #"\vbox{\immediate\closeout3\hbox{H}}"#] {
            XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
                preamble: #"\protected\def\changing{"# + program + "}")) {
                XCTAssertTrue(String(describing: $0).contains("Stream I/O inside a running head is unsupported"))
            }
        }
    }

    func testPendingBoundaryEffectsAreRejectedButNestedAftergroupRuns() throws {
        let local = try compile(#"\markright{\changing}\noindent Body."#,
            preamble: #"\protected\def\changing{\begingroup\aftergroup K H\endgroup}"#)
        XCTAssertEqual(heads(local), ["HK1"])
        XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
            preamble: #"\protected\def\changing{H\afterassignment\relax}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Pending afterassignment at the running-head boundary is unsupported"))
        }
        XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
            preamble: #"\makeatletter\def\ps@headings{\ps@empty\def\@oddhead{\hbox{}\rightmark\hfil\thepage}}\makeatother\pagestyle{headings}\protected\def\changing{\aftergroup\relax H}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Aftergroup at the outer running-head box boundary is unsupported"))
        }
    }

    func testCopiedStateRetainsOuterMacroScanRestrictions() throws {
        XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
            preamble: #"\def\stored{A\laterouter}\protected\def\changing{\edef\result{\unexpanded\expandafter{\stored}}\result}\outer\def\laterouter{B}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence while scanning"))
        }
    }

    func testCurrentNormalSpaceFactorMacroIsUsedAtShipout() throws {
        let custom = try compile(#"\markright{a? a}\noindent Body."#,
            preamble: #"\def\normalsfcodes{\frenchspacing}"#)
        let french = try compile(#"\markright{a? a}\noindent Body."#, preamble: #"\frenchspacing"#)
        XCTAssertEqual(custom.pages[0].runs.filter { $0.role == "header" }.map(\.xSP),
                       french.pages[0].runs.filter { $0.role == "header" }.map(\.xSP))
    }

    func testOutputRoutineSuppressesLabelsIndexAndGlossary() throws {
        let document = try compile(#"\markright{\label{head}\index{head}\glossary{head}H}\noindent Body."#)
        XCTAssertEqual(heads(document), ["H1"])
    }

    func testEmptyNormalSpaceFactorsSnapshotTheEntryMeaning() throws {
        let document = try compile(#"\nonfrenchspacing\def\frenchspacing{CHANGED}\ifx\normalsfcodes\savedspacing\typeout{BAREN-snapshot}\fi\markright{a? a}\noindent Body."#,
            preamble: #"\frenchspacing\let\savedspacing\frenchspacing\def\normalsfcodes{}"#)
        let french = try compile(#"\markright{a? a}\noindent Body."#, preamble: #"\frenchspacing"#)
        XCTAssertEqual(document.messages, ["BAREN-snapshot"])
        XCTAssertEqual(document.pages[0].runs.filter { $0.role == "header" }.map(\.xSP),
                       french.pages[0].runs.filter { $0.role == "header" }.map(\.xSP))
    }

    func testDifferentEmptyMacroMeaningsAreNotInitialized() throws {
        for prefix in [#"\long"#, #"\protected"#] {
            let document = try compile(#"\ifx\normalsfcodes\savedspacing\typeout{BAREN-preserved}\fi\noindent Body."#,
                preamble: prefix + #"\def\normalsfcodes{}\let\savedspacing\normalsfcodes"#)
            XCTAssertEqual(document.messages, ["BAREN-preserved"])
        }
    }

    func testMathAndConsumedOrCopiedRegistersHaveExplicitBoundaries() throws {
        for program in [#"$x$"#, #"\box0"#, #"\copy0"#, #"\setbox1=\copy0 H"#,
                        #"\vbox{\copy0}"#, #"\raise1pt\copy0"#] {
            XCTAssertThrowsError(try compile(#"\markright{\changing}\noindent Body."#,
                preamble: #"\setbox0=\hbox{H}\protected\def\changing{"# + program + "}")) {
                XCTAssertTrue(String(describing: $0).contains("inside a running head is unsupported"), String(describing: $0))
            }
        }
    }
}
