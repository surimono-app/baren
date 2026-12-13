import XCTest
@testable import BarenCore

final class LineBreakCommandTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}"# + body + #"\par\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testLevelsInspectAndRestoreJustOnePositiveSkip() throws {
        let preamble = #"""
        \makeatletter
        \@lowpenalty=13\@medpenalty=29\@highpenalty=42
        \def\snap{\edef\values{P=\the\lastpenalty;\the\lastskip;\the\lastkern}\typeout{\values}}
        \makeatother
        """#
        for (name, sign) in [(#"\linebreak"#, -1), (#"\nolinebreak"#, 1)] {
            for (level, magnitude) in [("[0]", 0), ("[1]", 13), ("[2]", 29), ("[3]", 42),
                                       ("[4]", 10000), ("", 10000), ("[5]", 10000), ("[-1]", 10000)] {
                let op = name + level
                let body = #"""
                \noindent A\#(op)\snap B\par
                \noindent A\hskip 2pt plus3pt minus1pt \#(op)\snap\unskip\snap B\par
                \noindent A\hskip -2pt \#(op)\snap B\par
                \noindent A\hfil \#(op)\snap B\par
                \noindent A\kern2pt\hskip1pt \#(op)\snap\unskip\snap\unpenalty\snap B\par
                """#
                let doc = try compile(body, preamble: preamble)
                let pen = "P=\(sign * magnitude);0.0pt;0.0pt"
                XCTAssertEqual(doc.messages, [pen, "P=0;2.0pt plus 3.0pt minus 1.0pt;0.0pt", pen, pen, pen,
                                               "P=0;1.0pt;0.0pt", pen, "P=0;0.0pt;2.0pt"], op)
            }
        }
    }

    func testDefaultAndExplicitLineBreaksMatchReferenceParagraph() throws {
        for (command, suffix) in [(#"\linebreak"#, ""), (#"\nolinebreak"#, "An-")] {
            for level in ["", "[4]"] {
                let doc = try compile(#"\hsize=116pt\noindent Text proof with some words. "# +
                                      command + level + " Another sentence here. A third sentence also fits.")
                let runs = try XCTUnwrap(doc.pages.first).runs
                let first = try XCTUnwrap(runs.first)
                XCTAssertEqual(runs.filter { $0.ySP == first.ySP }.map(\.text).joined(),
                               "Textproofwithsomewords." + suffix, command + level)
            }
        }
    }

    func testVerticalModeAndMalformedLevelsStop() {
        for op in [#"\linebreak"#, #"\nolinebreak"#] {
            XCTAssertThrowsError(try compile(op + "[1]No paragraph.")) {
                XCTAssertTrue(String(describing: $0).contains("no line here to end"), "\($0)")
            }
            XCTAssertThrowsError(try compile(#"\noindent A"# + op + "[X]B")) {
                XCTAssertTrue(String(describing: $0).contains("Expected integer"), "\($0)")
            }
        }
    }
}
