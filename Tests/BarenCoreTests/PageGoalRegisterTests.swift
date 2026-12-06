import XCTest
@testable import BarenCore

final class PageGoalRegisterTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}\topskip=10pt\baselineskip=12pt\parskip=0pt"# + body + #"\end{document}"#
        ], fontProfile: .computerModern).document
    }

    private func body(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }
    }

    func testGoalFreezesAtFirstBoxAndStandardOutputResetsTheRegister() throws {
        let document = try compile(#"""
        \vsize=20pt\noindent A\par
        \typeout{GOAL:A=\the\pagegoal/\the\vsize}
        \vsize=100pt\typeout{GOAL:B=\the\pagegoal/\the\vsize}
        \noindent B\par\noindent C\par
        \typeout{GOAL:C=\the\pagegoal/\the\vsize}
        """#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("GOAL:") },
                       ["GOAL:A=20.0pt/20.0pt", "GOAL:B=20.0pt/100.0pt", "GOAL:C=155.0pt/155.0pt"])
        XCTAssertEqual(body(document), ["A", "BC"])
    }

    func testAssignmentInsideParagraphDoesNotSplitItsHorizontalList() throws {
        let document = try compile(#"""
        \noindent A \vsize=20pt B\par
        \noindent C\par\noindent D\par
        """#)
        XCTAssertEqual(body(document), ["AB", "CD"])
        let first = document.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(first.first?.ySP, first.last?.ySP)
    }

    func testGroupRestorationLeavesTheCurrentGoalFrozen() throws {
        let document = try compile(#"""
        \vsize=155pt
        {\vsize=20pt\noindent A\par}
        \typeout{GOAL:A=\the\pagegoal/\the\vsize}
        \noindent B\par\noindent C\par
        """#)
        XCTAssertTrue(document.messages.contains("GOAL:A=20.0pt/155.0pt"))
        XCTAssertEqual(body(document), ["A", "BC"])
    }

    func testGlobalAssignmentInInternalBoxReachesTheOuterPage() throws {
        let document = try compile(#"""
        {\setbox0=\vbox{\global\vsize=20pt\hbox{X}}}
        \noindent A\par\noindent B\par\noindent C\par
        """#)
        XCTAssertEqual(body(document), ["A", "BC"])
    }

    func testFixedHeightOutputBoxKeepsItsHeightWhenReturnedToStandardOutput() throws {
        let document = try compile(#"""
        \newtoks\standard\standard=\output
        \newcount\calls
        \output{\global\advance\calls1\global\setbox2=\box255}
        \vsize=100pt
        \setbox0=\vbox{\hbox{A}\penalty-12000}\unvbox0
        \hbox{\typeout{BOXTRIGGER:INSIDE=\the\calls}B\write16{BOXTRIGGER:WRITE=written}}
        \typeout{BOXTRIGGER:BOX=\the\calls}
        \output=\standard
        \noindent\box2
        """#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BOXTRIGGER:") },
                       ["BOXTRIGGER:INSIDE=0", "BOXTRIGGER:BOX=1", "BOXTRIGGER:WRITE=written"])
        XCTAssertEqual(body(document), ["B", "A"])
    }

    func testShipoutWriteSeesOldVsizeBeforeStandardOutputResetsIt() throws {
        let document = try compile(#"""
        \vsize=100pt
        \noindent A\write16{GOAL:SHIP=\the\vsize}\par
        \newpage
        \typeout{GOAL:AFTER=\the\vsize}
        \noindent B\par
        """#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("GOAL:") },
                       ["GOAL:SHIP=100.0pt", "GOAL:AFTER=155.0pt"])
        XCTAssertEqual(body(document), ["A", "B"])
    }

    func testVsizeReadAndAssignmentObserveEarlierPageOutput() throws {
        for (operation, expected) in [("", "155.0pt"), (#"\advance\vsize10pt"#, "165.0pt"),
                                      (#"\vsize=100pt"#, "100.0pt")] {
            let document = try compile(#"\vsize=20pt\noindent A\par\noindent B\par\noindent C\par"#
                + operation + #"\typeout{GOAL:DIRECT=\the\vsize}"#)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("GOAL:") }, ["GOAL:DIRECT=" + expected])
        }
    }
}
