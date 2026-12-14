import XCTest
@testable import BarenCore

final class HorizontalRuleTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#],
            fontProfile: .computerModern)
    }

    func testRulesResetPreviousDepthEvenWhenTheyPaintNothing() throws {
        let document = try compile(#"""
        \hrule height0pt
        \dimen0=\prevdepth\typeout{TOP=\number\dimen0}
        \noindent Before.\par\hrule width80pt height2pt depth1pt
        \dimen0=\prevdepth\typeout{RULE=\number\dimen0}
        \noindent After.\par\hrule height0pt
        \dimen0=\prevdepth\typeout{ZERO=\number\dimen0}
        \noindent Last.\par
        """#)
        XCTAssertEqual(document.messages, ["TOP=-65536000", "RULE=-65536000", "ZERO=-65536000"])
        let rules = document.pages.flatMap(\.rules)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?.widthSP, 80 * 65536)
        XCTAssertEqual(rules.first?.heightSP, 3 * 65536)
    }

    func testOuterRuleEndsAnOrdinaryParagraph() throws {
        let inline = try compile(#"\noindent Before\hrule width20pt height1pt\noindent After\par"#)
        let explicit = try compile(#"\noindent Before\par\hrule width20pt height1pt\noindent After\par"#)
        XCTAssertEqual(inline.pages.flatMap(\.runs).map(\.ySP), explicit.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertEqual(inline.pages.flatMap(\.rules).map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] },
                       explicit.pages.flatMap(\.rules).map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] })
    }

    func testRunningRulesInheritTheWidestBoxOrFixedRule() throws {
        let document = try compile(#"""
        \hrule height2pt depth1pt
        \hbox to 29pt{A\hfil}\hrule height3pt
        \hbox to 53pt{B\hfil}\hrule
        """#)
        let rules = document.pages.flatMap(\.rules)
        XCTAssertEqual(rules.map(\.widthSP), Array(repeating: 53 * 65536, count: 3))
        XCTAssertEqual(rules.first?.heightSP, 3 * 65536)
        let empty = try compile(#"\hrule height2pt\hrule width30pt height0pt\hrule\hbox{X}"#)
        XCTAssertEqual(empty.pages.flatMap(\.rules).map(\.widthSP), [30 * 65536, 30 * 65536])
    }

    func testUnboxedRulesInheritTheReceivingListWidth() throws {
        let doc = try compile(#"""
        \setbox0=\vbox{\hrule height3pt\hbox to20pt{A\hfil}\hrule}
        \unvcopy0\hbox to60pt{B\hfil}\unvbox0\hrule
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP), Array(repeating: 60 * 65536, count: 5))
    }

    func testOnlyRunningRulesLeaveNoInk() throws {
        let doc = try compile(#"\hrule height3pt\hrule height1pt depth2pt"#)
        XCTAssertTrue(doc.pages.flatMap(\.rules).isEmpty)
        XCTAssertFalse(doc.pages.contains { $0.paintOrder?.contains { $0.kind == "rule" } == true })
    }

    func testPageBreakSeparatesEnclosingWidths() throws {
        let doc = try compile(#"""
        \hrule height1pt\hbox to20pt{A\hfil}\hrule
        \newpage
        \hbox to68pt{B\hfil}\hrule height2pt
        """#)
        XCTAssertEqual(doc.pages.map { $0.rules.map(\.widthSP) }, [[20 * 65536, 20 * 65536], [68 * 65536]])
    }

    func testRestrictedHorizontalModeIsDiagnosed() throws {
        XCTAssertThrowsError(try compile(#"\hbox{X\hrule width10pt height0pt}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("restricted horizontal mode"))
        }
    }
}
