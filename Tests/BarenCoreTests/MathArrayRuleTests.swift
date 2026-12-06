import XCTest
@testable import BarenCore

final class MathArrayRuleTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \baselineskip=12pt\arraycolsep=5pt\arrayrulewidth=.4pt\doublerulesep=2pt
        \setbox11=\hbox{\vrule height.7\baselineskip depth.3\baselineskip width0pt}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testOriginalBoundarySpacingAndRuleCount() throws {
        let cases: [(String, Int64, Int)] = [
            (#"|l|r|"#, 1998242, 6), (#"||c||c||"#, 2391458, 12),
            (#"@{}|c|@{}c@{}|"#, 1355989, 6), (#"|@{}c@{}|c|@{\quad}"#, 2024457, 6),
            (#"*{2}{|c}|"#, 1998242, 6)
        ]
        for (spec, width, rules) in cases {
            let output = try compile("\\setbox0=\\hbox{$\\begin{array}{" + spec + #"}a&b\\c&d\end{array}$}\typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0"#)
            XCTAssertEqual(output.document.messages, ["BOX=\(width)/950272/622592"], spec)
            XCTAssertEqual(output.document.pages.flatMap(\.rules).count, rules, spec)
        }
    }

    func testOddRuleWidthRoundingAndShortRows() throws {
        let odd = try compile(#"""
        \arrayrulewidth=26215sp\doublerulesep=3pt\arraycolsep=4pt
        \setbox0=\hbox{$\begin{array}{||c||r||}a&\frac{b}{c}\\d&e\end{array}$}
        \typeout{ODD=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(odd.document.messages, ["ODD=2376317/963329/635648"])
        let short = try compile(#"\setbox0=\hbox{$\begin{array}{|c|c|}a&b\\c\end{array}$}\typeout{SHORT=\number\wd0}\box0"#)
        XCTAssertEqual(short.document.messages, ["SHORT=1938394"])
        XCTAssertEqual(short.document.pages.flatMap(\.rules).count, 5)
    }

    func testRepeatedRulePreambleStopsBeforeExcessiveAllocation() throws {
        XCTAssertThrowsError(try compile(#"$\begin{array}{*{128}{*{33}{|}}c}a\end{array}$"#)) { error in
            XCTAssertTrue(String(describing: error).contains("4096 preamble rules"))
        }
    }

    func testZeroWidthRulesDoNotPaint() throws {
        let output = try compile(#"\arrayrulewidth=0pt $\begin{array}{||c||}a\\b\end{array}$"#)
        XCTAssertTrue(output.document.pages.flatMap(\.rules).isEmpty)
    }
}
