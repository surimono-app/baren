import XCTest
@testable import BarenCore

final class MathControlSpaceTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let entry = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": entry], fontProfile: .computerModern)
    }

    func testControlSpaceIsCapturedFromTheSurroundingTextFont() throws {
        let result = try compile(#"""
        \def\measure#1{\setbox0=\hbox{$#1$}\typeout{\number\wd0}}
        \measure{ }\measure{\ }\measure{\ \ }\measure{\displaystyle\ }\measure{\scriptstyle\ }\measure{\scriptscriptstyle\ }
        {\spaceskip=8pt plus 5fil minus 2pt\measure{\ }}
        {\xspaceskip=9pt plus 4pt\measure{\ }}
        {\spaceskip=0pt plus 3fil\measure{\ }}
        {\fontdimen2\font=7pt\measure{\ }}
        X
        """#)
        XCTAssertEqual(result.messages, ["0", "218453", "436906", "218453", "218453", "218453",
                                        "524288", "218453", "0", "458752"])
    }

    func testStretchShrinkAndAliasUseNormalPhysicalGlue() throws {
        func coordinates(_ insertion: String, spread: String) throws -> [Int64] {
            let source = #"\spaceskip=8pt plus 5fil minus 2pt\let\oldspace=\ \noindent\hbox spread "# + spread
                + #"{$x"# + insertion + #"y$\hskip0pt plus 1fil minus 2pt X}Z"#
            return try compile(source).pages[0].runs.map(\.xSP)
        }
        for spread in ["12pt", "-2pt"] {
            let explicit = try coordinates(#"\hskip8pt plus 5fil minus 2pt "#, spread: spread)
            XCTAssertEqual(try coordinates(#"\ "#, spread: spread), explicit)
            XCTAssertEqual(try coordinates(#"\oldspace "#, spread: spread), explicit)
        }
    }

    func testExpressionOnlyAPIUsesTheTextSizeEvenInAScriptStyle() throws {
        let metrics = try EngineJob.fixedFontMetrics.get()
        let glue = try XCTUnwrap(metrics.interwordGlue(at: 655360))
        let space = try DisplayMath.typeset(#"\scriptscriptstyle\ "#, sizeSP: 655360, metrics: metrics)
        XCTAssertEqual(space.widthSP, glue.space)
    }
}
