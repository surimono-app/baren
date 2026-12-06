import XCTest
@testable import BarenCore

final class TextTabularRuleTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \baselineskip=12pt\tabcolsep=6pt\arrayrulewidth=.4pt\doublerulesep=2pt
        \setbox11=\hbox{\vrule height.7\baselineskip depth.3\baselineskip width0pt}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testOriginalColumnBoundaryOrderAndShortRows() throws {
        // Original pdfTeX/LaTeX values in text-tabular-rules/expected.json.
        let cases: [(String, String, Int64, Int)] = [
            (#"|l|r|"#, #"a&b\\c&d"#, 2264637, 6),
            (#"||c||c||"#, #"a&b\\c&d"#, 2657853, 12),
            (#"@{}|c|@{}c@{}|"#, #"a&b\\c&d"#, 1491312, 6),
            (#"|@{}c@{}|c|@{\quad}"#, #"a&b\\c&d"#, 2159780, 6),
            (#"*{2}{|c}|"#, #"a&b\\c&d"#, 2264637, 6),
            (#"|c|c|"#, #"a&b\\c"#, 2264637, 5),
            (#"|c|c|c|"#, #"a&b\\c"#, 2264637, 5)
        ]
        for (spec, cells, width, rules) in cases {
            let output = try compile("\\setbox0=\\hbox{\\begin{tabular}{" + spec + "}" + cells
                + #"\end{tabular}}\typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0"#)
            XCTAssertEqual(output.document.messages, ["BOX=\(width)/950272/622592"], spec)
            XCTAssertEqual(output.document.pages.flatMap(\.rules).count, rules, spec)
        }
    }

    func testOddRuleWidthsAndVerticalRuleSuppression() throws {
        let odd = try compile(#"""
        \arrayrulewidth=26215sp\doublerulesep=3pt\tabcolsep=4pt
        \setbox0=\hbox{\begin{tabular}{||c||r||}a&b\\c&d\end{tabular}}
        \typeout{ODD=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(odd.document.messages, ["ODD=2330179/950272/622592"])
        XCTAssertEqual(odd.document.pages.flatMap(\.rules).map(\.widthSP), Array(repeating: 26215, count: 12))
        let zero = try compile(#"\arrayrulewidth=0pt\begin{tabular}{||l||}A\\B\end{tabular}"#)
        XCTAssertTrue(zero.document.pages.flatMap(\.rules).isEmpty)
    }

    func testHorizontalRulesPreserveTableDimensions() throws {
        let output = try compile(#"""
        \setbox0=\hbox{\begin{tabular}{|c|c|}\hline A&B\\\hline C&D\\\hline\end{tabular}}
        \typeout{BOX=\number\wd0/\number\ht0/\number\dp0}\box0
        """#)
        XCTAssertEqual(output.document.messages, ["BOX=2565010/989593/661913"])
        XCTAssertEqual(output.document.pages.flatMap(\.rules).count, 9)
    }

    func testRuleBudgetsRejectRepeatedPreamblesAndLargeTables() throws {
        XCTAssertThrowsError(try compile(#"\begin{tabular}{*{128}{*{33}{|}}c}A\end{tabular}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("4096 preamble rules"))
        }
        let manyRows = String(repeating: #"A\\"#, count: 9)
        XCTAssertThrowsError(try compile(#"\begin{tabular}{*{128}{*{32}{|}}c}"# + manyRows + #"\end{tabular}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("32768 painted rules"))
        }
    }
}
