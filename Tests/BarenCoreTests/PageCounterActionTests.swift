import Foundation
import XCTest
@testable import BarenCore

final class PageCounterActionTests: XCTestCase {
    private func compileArticle(_ text: String) throws -> PageDocument {
        let source = text.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\documentclass[twocolumn]{article}"#, with: #"\documentclass{probe}\twocolumn"#)
        // The independent comparison tool loads unchanged article.cls.
        // Unit tests supply its relevant initial geometry and text settings.
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt
        \def\ps@headings{\def\@oddhead{{\slshape\rightmark}\hfil\thepage}\let\@evenhead\@oddhead\let\@oddfoot\@empty\let\@evenfoot\@empty}
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    private func frozen(_ name: String) throws -> PageDocument {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/page-counter-actions")
        let source = try String(contentsOf: folder.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let document = try compileArticle(source)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("expected.json")))
            as! [String: [String: Any]]
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") }, expected[name]!["trace"] as! [String])
        return document
    }

    func testMeasuredBoxesRestoreLocalAssignmentsAndRetainGlobalPageWrites() throws {
        let result = try compileArticle(#"""
        \documentclass{article}
        \begin{document}
        \count0=7
        \setbox0=\hbox{\count0=0 \count0=18
          {\count0=19 \typeout{BAREN-CHILD=\thepage}}
          \typeout{BAREN-BOX=\thepage}\thepage}
        \typeout{BAREN-BACK=\thepage}\noindent\box0\par
        {\count0=23
         \setbox0=\hbox{\count0=24 \global\count0=25
             \count0=26 \typeout{BAREN-GLOBAL-LOCAL=\thepage}\thepage}
         \typeout{BAREN-PARENT=\thepage}\noindent\box0\par}
        \typeout{BAREN-REST=\thepage}\newpage
        \typeout{BAREN-NEXT=\thepage}\noindent End
        \end{document}
        """#)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-CHILD=19", "BAREN-BOX=18", "BAREN-BACK=7", "BAREN-GLOBAL-LOCAL=26",
            "BAREN-PARENT=25", "BAREN-REST=25", "BAREN-NEXT=26"
        ])
        XCTAssertEqual(result.pages.map { $0.runs.map(\.text).joined() }, ["182625", "End26"])
    }

    func testPhysicalShipoutAndManualStepsHaveOriginalOrder() throws {
        XCTAssertEqual(try frozen("physical-and-manual").pages.count, 2)
    }

    func testNestedCounterResetsAndBothOutputGroupsRestoreLocalAssignments() throws {
        XCTAssertEqual(try frozen("nested-and-groups").pages.count, 2)
    }

    func testTwoColumnsRunTheActionOncePerPhysicalSheet() throws {
        XCTAssertEqual(try frozen("twocolumn").pages.count, 2)
    }

    func testEachOutputExpandsTheCurrentDefinitionIncludingTheFinalPage() throws {
        XCTAssertEqual(try frozen("redefinition").pages.count, 3)
    }

    func testNaturalPageBreaksRunTheActionBeforeReturningToTheDocument() throws {
        XCTAssertEqual(try frozen("natural-breaks").pages.count, 3)
    }

    func testLongParagraphUpdatesTheFollowingHeaderBeforeTheNextPageIsBuilt() throws {
        let document = try frozen("multi-output-head")
        XCTAssertEqual(document.pages.count, 15)
        let headings = document.pages.map { page in
            page.runs.filter { $0.role == "header" }.map(\.text).joined()
        }
        XCTAssertEqual(headings.first, "A1")
        XCTAssertEqual(headings.dropFirst(), (1..<15).map { "\($0)\($0 + 1)" }[...])
    }

    func testOutputCallbacksReadThePhysicalPageMarksColumnsAndGroups() throws {
        XCTAssertEqual(try frozen("output-snapshot").pages.count, 2)
    }

    func testLateDefinitionDoesNotRunOnAnEarlierPage() throws {
        XCTAssertEqual(try frozen("late-hook").pages.count, 2)
    }

    func testWritesAndActionsReadTheTriggeringOutputDimensions() throws {
        for (name, count) in [("write-pagegoal", 3), ("hook-pagegoal", 2), ("hook-pretail", 6),
                              ("hook-naturaldims", 4), ("hook-output-tail", 4),
                              ("hook-output-two-dims", 2), ("hook-output-two-natural", 2)] {
            XCTAssertEqual(try frozen(name).pages.count, count, name)
        }
    }

    func testActionRunsInInternalVerticalMode() throws {
        XCTAssertEqual(try frozen("hook-mode").pages.count, 2)
    }

    func testExplicitZeroPenaltyKeepsItsIdentityAndContributesHeldDepth() throws {
        for name in ["penalty-zero-without-descender", "penalty-zero-with-descender"] {
            XCTAssertEqual(try frozen(name).pages.count, 2, name)
        }
    }

    func testActionAssignmentToDeadcyclesSurvivesShipoutReset() throws {
        XCTAssertEqual(try frozen("hook-deadcycles").pages.count, 2)
    }

    func testWriteInspectionDoesNotReenterAndLoseAFollowingPage() throws {
        for name in ["write-ifhmode-lost", "write-pagegoal-lost"] {
            let document = try frozen(name)
            XCTAssertEqual(document.pages.count, 3, name)
            let text = document.pages.map { $0.runs.map(\.text).joined() }
            for (page, word) in ["Alpha", "Bravo", "Charlie"].enumerated() {
                XCTAssertTrue(text.indices.contains(page) && text[page].contains(word), "\(name): missing \(word)")
            }
        }
    }

    func testPreviouslyUnsupportedPendingAfterassignmentUsesTheOriginalOutputGroup() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/page-counter-actions-negative")
        let source = try String(contentsOf: folder.appendingPathComponent("pending-hook.tex"), encoding: .utf8)
        // Keep the historical fixture and original observations unchanged;
        // 0.35 resolves this former explicit compatibility boundary.
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("expected.json")))
            as! [String: [String: Any]]
        let document = try compileArticle(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") }, expected["pending-hook"]!["trace"] as! [String])
        XCTAssertEqual(document.pages.count, 2)
    }

    private func compile(_ program: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\makeatletter"# + program])
    }

    func testFollowingActionMayAssignAChildAfterItsReset() throws {
        let doc = try compile(#"""
        \newcounter{child}[page]
        \g@addto@macro\cl@page{\setcounter{child}{9}}
        \begin{document}\setcounter{child}{4}Alpha\newpage
        \typeout{CHILD=\arabic{child}}Bravo\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["CHILD=9"])
    }

    func testReplacingTheResetListRemovesItsOldChildren() throws {
        let doc = try compile(#"""
        \newcounter{child}[page]\def\cl@page{}
        \begin{document}\setcounter{child}{4}Alpha\newpage
        \typeout{CHILD=\arabic{child}}Bravo\end{document}
        """#)
        XCTAssertEqual(doc.messages, ["CHILD=4"])
    }

    func testOutputSideEffectsOutsideTheSupportedStateContractDiagnose() {
        for action in [#"Text"#, #"\setcounter{page}{20}"#, #"\write16{later}"#, #"\hskip2pt"#] {
            XCTAssertThrowsError(try compile(#"\def\cl@page{"# + action
                + #"}\begin{document}Alpha\end{document}"#)) { error in
                let expected = action == #"\setcounter{page}{20}"#
                    ? "The standard page counter must advance globally by one exactly once"
                    : "page-counter output actions"
                XCTAssertTrue(String(describing: error).contains(expected), String(describing: error))
            }
        }
    }

    func testUnknownResetActionStillStopsCompilation() {
        XCTAssertThrowsError(try compile(#"\def\cl@page{\UnknownReset}\begin{document}Alpha\end{document}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("UnknownReset"))
        }
    }
}
