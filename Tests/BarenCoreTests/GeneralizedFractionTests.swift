import XCTest
@testable import BarenCore

final class GeneralizedFractionTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}\begin{document}"# + source + #"\end{document}"#])
    }

    func testAllSixPrimitivesPreserveTheirMeaningThroughLet() throws {
        for name in ["over", "atop", "above", "overwithdelims", "atopwithdelims", "abovewithdelims"] {
            let operands = (name.hasSuffix("withdelims") ? ".." : "") + (name.hasPrefix("above") ? "1pt " : "")
            let source = "\\let\\saved\\" + name + "\\def\\" + name + "{9}" +
                "\\message{\\meaning\\saved}A$12\\saved " + operands + "3$Z"
            let doc = try compile(source)
            XCTAssertTrue(doc.messages.contains("\\" + name))
            XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "math" }.map(\.text), ["1", "2", "3"])
            XCTAssertEqual(doc.pages[0].rules.count, name.hasPrefix("atop") ? 0 : 1)
        }
    }

    func testUnchosenBranchRestoresTheMathModeAndEveryMathRunsOnEachEntry() throws {
        let doc = try compile(#"\everymath{\ifmmode1\else9\fi}\everydisplay{2}A$x$B\(y\)C\[z\]D\ifmmode9\else8\fi"#)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "math" }.map(\.text), ["1","x","1","y","2","z"])
        XCTAssertTrue(doc.pages[0].runs.contains { $0.text.contains("8") })
    }

    func testGroupedAssignmentsAndSavedThicknessInMath() throws {
        let doc = try compile(#"\dimen0=1pt A\[{\dimen0=2pt 1\above\dimen0 2}{3\above\dimen0 4}\]\message{WIDTH=\the\dimen0}"#)
        XCTAssertTrue(doc.messages.contains("WIDTH=1.0pt"))
        XCTAssertEqual(doc.pages[0].rules.map(\.heightSP), [131072, 65536])
    }

    func testInlineFormulaKeepsTextOnItsBaselineAndRespectsMathSurround() throws {
        let defaultDoc = try compile("A$x^2$Z")
        let wider = try compile(#"\mathsurround=2pt A$x^2$Z"#)
        let a = defaultDoc.pages[0].runs, b = wider.pages[0].runs
        XCTAssertEqual(a.map(\.text), ["A","x","2","Z"])
        XCTAssertEqual(a[0].ySP, a[1].ySP)
        XCTAssertEqual(a[0].ySP, a[3].ySP)
        XCTAssertEqual(b[1].xSP - a[1].xSP, 2 * 65536)
        XCTAssertEqual(b[3].xSP - a[3].xSP, 4 * 65536)
    }

    func testInlineErrorsRetainTheSourceAndRejectAmbiguousLists() {
        for source in [#"A$1\over2\atop3$Z"#, #"A$1\overwithdelims(a2$Z"#,
                       #"A\(x\]Z"#, #"A$x"#, #"A$\begingroup x$Z"#] {
            XCTAssertThrowsError(try compile(source), source) { error in
                XCTAssertTrue(String(describing: error).contains("main.tex:1"), String(describing: error))
            }
        }
    }

    func testMathShiftsAndScriptsUseTokenMeaningsAndCatcodes() throws {
        let doc = try compile(#"\let\stopmath=$\catcode33=7\relax A$x!2\stopmath Z"#)
        let math = doc.pages[0].runs.filter { $0.role == "math" }
        XCTAssertEqual(math.map(\.text), ["x", "2"])
        XCTAssertLessThan(math[1].ySP, math[0].ySP)
        XCTAssertThrowsError(try compile(#"\catcode94=12\relax A$x^2$"#))
    }

    func testPrimitiveGeometryCanBeConfiguredAndOverlargeDimensionsReject() throws {
        let metrics = try TeXFontMetrics(data: Baren.resource("barenroman", "tfm"))
        let normal = try DisplayMath.typeset(#"1\over2"#, sizeSP: 655360, metrics: metrics)
        let narrow = try DisplayMath.typeset(#"1\over2"#, sizeSP: 655360, metrics: metrics,
                                             parameters: MathParameters(nullDelimiterSpaceSP: 0))
        XCTAssertEqual(normal.widthSP - narrow.widthSP, 157286)
        XCTAssertEqual(narrow.rules[0].xSP, 0)
        XCTAssertThrowsError(try DisplayMath.typeset("x", sizeSP: 655360, metrics: metrics,
                                                     parameters: MathParameters(scriptSpaceSP: .max)))
    }
}
