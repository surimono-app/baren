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

    func testUnsupportedEnclosingWidthsAndRestrictedHorizontalModeAreDiagnosed() throws {
        XCTAssertThrowsError(try compile(#"\hrule height1pt X"#)) { error in
            XCTAssertTrue(String(describing: error).contains("running-width horizontal rule"))
        }
        XCTAssertThrowsError(try compile(#"\hbox{X\hrule width10pt height0pt}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("restricted horizontal mode"))
        }
    }
}
