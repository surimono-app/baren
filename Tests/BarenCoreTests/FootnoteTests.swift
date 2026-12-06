import XCTest
@testable import BarenCore

final class FootnoteTests: XCTestCase {
    func testClassReceivesOriginalMarkAndFootnoteBody() throws {
        let document = #"""
        \documentclass{probe}\begin{document}
        A\footnote{one}\footnotemark[7]\footnotetext[7]{seven}\footnotemark
        \typeout{COUNT=\arabic{footnote}}
        \end{document}
        """#
        let cls = #"""
        \ProvidesClass{probe}
        \def\@makefnmark{\typeout{MARK=\@thefnmark}}
        \long\def\@footnotetext#1{\typeout{BODY=\@thefnmark/#1}}
        """#
        let pages = try Baren.compile(entry: "main.tex", files: ["main.tex": document, "probe.cls": cls])
        let records = pages.messages.filter { $0.contains("=") }
        XCTAssertEqual(records, ["MARK=1", "BODY=1/one", "MARK=7", "BODY=7/seven", "MARK=2", "COUNT=2"])
    }

    private func compileInsertions(_ body: String) throws -> CompilationOutput {
        let source = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"""
            \ProvidesClass{probe}
            \def\note#1{\insert\footins{\hbox{#1}}}
            \def\footnoterule{\kern-2pt\hrule width20pt height1pt\kern1pt}
            """#
        ], fontProfile: .computerModern)
    }

    func testInlineAndVerticalInsertionKeepTheBodyAndShipWithTheirCall() throws {
        let output = try compileInsertions(#"""
        A\note{X}B\par\note{Y}\newpage C\note{Z}D
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.count, 2)
        guard pages.count == 2 else { return }
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "footnote" }.map(\.text).joined() }, ["XY", "Z"])
        XCTAssertEqual(pages.map { $0.runs.filter { $0.role == "body" }.map(\.text).joined() }, ["AB", "CD"])
        XCTAssertEqual(pages.map { $0.rules.map(\.widthSP) }, [[20 * 65_536], [20 * 65_536]])
        XCTAssertEqual(pages[0].runs.first { $0.text == "A" }?.ySP, pages[0].runs.first { $0.text == "B" }?.ySP)
    }

    func testSeparatorIsEvaluatedAtEachShipout() throws {
        let output = try compileInsertions(#"""
        A\note{X}\def\footnoterule{\hrule width27pt height1pt}\newpage
        B\note{Y}\def\footnoterule{}C
        """#)
        XCTAssertEqual(output.document.pages.map { $0.rules.map(\.widthSP) }, [[27 * 65_536], []])
    }

    func testUnrecognizedInsertionClassAndScaledInsertionReportTheCause() throws {
        for (body, expected) in [(#"\insert42{\hbox{X}}"#, "insertion class"),
                                 (#"\count\footins=500 A\note{X}"#, "scaled footnote")] {
            XCTAssertThrowsError(try compileInsertions(body)) { error in
                XCTAssertTrue(String(describing: error).contains(expected), String(describing: error))
            }
        }
    }
}
