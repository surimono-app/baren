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

    func testLaTeXRuleUsesRaisedBoxDimensionsEvenWhenThereIsNoInk() throws {
        let cases: [(String, String, Int)] = [
            (#"\rule[-2pt]{3pt}{5pt}"#, "196608/196608/131072", 1),
            (#"\rule[2pt]{4pt}{6pt}"#, "262144/524288/0", 1),
            (#"\rule[-3pt]{4pt}{1pt}"#, "262144/0/196608", 1),
            (#"\rule{0pt}{15pt}"#, "0/983040/0", 0),
            (#"\rule{4pt}{0pt}"#, "262144/0/0", 0),
            (#"\rule[3pt]{4pt}{-2pt}"#, "262144/65536/0", 0),
        ]
        for (rule, dimensions, ink) in cases {
            let result = try compile(#"\setbox0=\hbox{$"# + rule
                + #"$}\typeout{DIM=\number\wd0/\number\ht0/\number\dp0}\noindent\box0"#).document
            XCTAssertEqual(result.messages, ["DIM=" + dimensions], rule)
            XCTAssertEqual(result.pages.flatMap(\.rules).count, ink, rule)
        }
    }

    func testMathRuleIsANaturalBoxInScriptsAndDelimitedExpressions() throws {
        for pattern in [#"x@^2"#, #"a_{@}"#, #"\frac{@x}{y}"#, #"\left[ a@ \right]"#,
                        #"\scriptstyle @x"#, #"\mathchoice{D}{@}{S}{Q}"#,
                        #"\begin{array}{c|c}@&x\\y&z\end{array}"#] {
            func typeset(_ insertion: String) throws -> BarenPage {
                let body = #"\noindent A$"# + pattern.replacingOccurrences(of: "@", with: insertion) + "$B"
                return try XCTUnwrap(compile(body).document.pages.first)
            }
            let explicit = try typeset(#"\hbox{\vrule width3pt height7pt depth-2pt}"#)
            let rule = try typeset(#"\rule[\dimexpr4pt-2pt\relax]{3pt}{5pt}"#)
            XCTAssertEqual(rule.runs.map(\.text), explicit.runs.map(\.text), pattern)
            XCTAssertEqual(rule.runs.map(\.xSP), explicit.runs.map(\.xSP), pattern)
            XCTAssertEqual(rule.runs.map(\.ySP), explicit.runs.map(\.ySP), pattern)
            XCTAssertEqual(rule.rules.map(\.xSP), explicit.rules.map(\.xSP), pattern)
            XCTAssertEqual(rule.rules.map(\.ySP), explicit.rules.map(\.ySP), pattern)
            XCTAssertEqual(rule.rules.map(\.widthSP), explicit.rules.map(\.widthSP), pattern)
            XCTAssertEqual(rule.rules.map(\.heightSP), explicit.rules.map(\.heightSP), pattern)
            XCTAssertTrue(rule.rules.contains { $0.widthSP == 196608 && $0.heightSP == 327680 })
        }
    }

    func testRuleOperandsAreScannedInsideTheBoxAndScratchDimensionsAreRestored() throws {
        let doc = try compile(#"""
        \makeatletter\@tempdima=7pt\@tempdimb=8pt\@tempdimc=9pt\dimen8=1pt
        \noindent A{\everyhbox{\dimen8=4pt X}$x\rule{\dimen8}{3pt}y$}B%
        \typeout{SAVED=\number\@tempdima/\number\@tempdimb/\number\@tempdimc/\number\dimen8}
        """#).document
        XCTAssertEqual(doc.messages, ["SAVED=458752/524288/589824/65536"])
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "AxXyB")
        XCTAssertEqual(doc.pages[0].rules.map(\.widthSP), [262144])
    }

    func testMaterialAfterDisplayAlignmentCannotBeHiddenInARule() {
        XCTAssertThrowsError(try compile(#"$$\halign{#\cr x\cr}\rule{1pt}{1pt}$$"#))
    }

    func testInvalidMathRuleDimensionsMustFail() throws {
        for source in [#"\rule{1pt}{\notdefined}"#, #"\rule[9000pt]{3pt}{9000pt}"#,
                       #"\rule[2pt]{bad}{5pt}"#, #"\rule{1pt}"#] {
            XCTAssertThrowsError(try compile("$a" + source + "$"), source)
        }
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
