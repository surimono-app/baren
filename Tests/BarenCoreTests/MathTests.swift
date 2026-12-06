import Foundation
import XCTest
@testable import BarenCore

final class MathTests: XCTestCase {
    private let size: Int64 = 10 * 65536

    private func font() throws -> TeXFontMetrics {
        try TeXFontMetrics(data:Baren.resource("barenroman","tfm"))
    }

    func testNegativeNullDelimiterKeepsSignedLogicalAdvance() throws {
        let metrics = try font()
        let expression = #"{a\over b}"#
        let zero = try DisplayMath.typeset(expression, sizeSP: size, metrics: metrics, presentation: .inline,
                                           parameters: .init(nullDelimiterSpaceSP: 0))
        let negative = try DisplayMath.typeset(expression, sizeSP: size, metrics: metrics, presentation: .inline,
                                               parameters: .init(nullDelimiterSpaceSP: -20*65536))
        XCTAssertEqual(negative.widthSP, zero.widthSP - 40*65536)
        XCTAssertLessThan(negative.widthSP, 0)
    }

    func testAliasedDoubleShiftCreatesDisplay() throws {
        func layout(_ body: String) throws -> [GlyphRun] {
            let src = #"\documentclass{baren}\begin{document}\let\D=$\noindent "# + body + #"\end{document}"#
            return try Baren.compile(entry: "main.tex", files: ["main.tex":src]).pages[0].runs
        }
        let expected = try layout("A$$x$$Z")
        let actual = try layout(#"A\D\D x\D\D Z"#)
        XCTAssertEqual(actual.map(\.xSP), expected.map(\.xSP))
        XCTAssertEqual(actual.map(\.ySP), expected.map(\.ySP))
    }

    func testAtomUsesBundledTfm() throws {
        let m = try font()
        let x = try DisplayMath.typeset("x",sizeSP:size,metrics:m)
        XCTAssertEqual(x.runs.count,1)
        XCTAssertEqual(x.runs[0].advanceSP,m.width(of:120,at:size))
        XCTAssertEqual(x.widthSP,m.width(of:120,at:size))
        XCTAssertEqual(x.ascentSP,m.height(of:120,at:size))
        XCTAssertEqual(x.descentSP,m.depth(of:120,at:size))
    }

    func testFractionHasCenteredRunsAndClearance() throws {
        let m = try font()
        let b = try DisplayMath.typeset(#"\frac{nn}{d}"#,sizeSP:size,metrics:m)
        let rule = try XCTUnwrap(b.rules.first)
        let tops = b.runs.filter { $0.text == "n" }
        let d = try XCTUnwrap(b.runs.first { $0.text == "d" })
        XCTAssertEqual(tops.count,2)
        XCTAssertEqual(b.rules.count,1)
        // TeX gives each null delimiter 1.2pt. Only the numerator/denominator
        // span is covered by the rule; DVI measures 727450sp for these glyphs.
        XCTAssertEqual(rule.widthSP, 727450)
        XCTAssertEqual(rule.xSP, 78643)
        XCTAssertEqual(b.widthSP, rule.widthSP + 2 * 78643)
        let left = try XCTUnwrap(tops.first)
        let right = try XCTUnwrap(tops.last)
        let topWidth = right.xSP + right.advanceSP - left.xSP
        XCTAssertLessThanOrEqual(abs(2*left.xSP + topWidth - b.widthSP),1)
        XCTAssertLessThanOrEqual(abs(2*d.xSP + d.advanceSP - b.widthSP),1)
        let topDepth = try XCTUnwrap(m.depth(of:110,at:left.sizeSP))
        let bottomHeight = try XCTUnwrap(m.height(of:100,at:d.sizeSP))
        XCTAssertLessThan(left.ySP + topDepth,rule.ySP)
        XCTAssertGreaterThan(d.ySP - bottomHeight,rule.ySP + rule.heightSP)
    }

    func testScriptsShareBaseAndDoNotOverlap() throws {
        let m = try font()
        let box = try DisplayMath.typeset("x^{2}_{i}",sizeSP:size,metrics:m)
        let x = try XCTUnwrap(box.runs.first { $0.text == "x" })
        let sup = try XCTUnwrap(box.runs.first { $0.text == "2" })
        let sub = try XCTUnwrap(box.runs.first { $0.text == "i" })
        XCTAssertEqual(x.ySP,0)
        XCTAssertEqual(sup.xSP,sub.xSP)
        // Baren Roman has zero italic correction. The script begins at the
        // end of x; the configured scriptspace follows the script box.
        XCTAssertEqual(sup.xSP, x.xSP + x.advanceSP)
        XCTAssertLessThan(sup.ySP,0)
        XCTAssertGreaterThan(sub.ySP,0)
        let sd = try XCTUnwrap(m.depth(of:50,at:sup.sizeSP))
        let sh = try XCTUnwrap(m.height(of:105,at:sub.sizeSP))
        XCTAssertLessThan(sup.ySP + sd,sub.ySP - sh)
        let reversed = try DisplayMath.typeset("x_i^2",sizeSP:size,metrics:m)
        XCTAssertEqual(reversed.runs,box.runs)
    }

    func testNestedFractionAndAtomErrors() throws {
        let m = try font()
        let nested = try DisplayMath.typeset(#"\frac{a}{\frac{x_1}{b+c}}"#,sizeSP:size,metrics:m)
        XCTAssertEqual(nested.rules.count,2)
        XCTAssertEqual(nested.runs.map(\.text),["a","x","1","b","+","c"])
        for source in ["", "x^", "x^^2", "x_1_2", #"\frac{x}"#, #"\unknownmath"#, "λ", "}", "{x", "$x$", String(repeating:"{",count:40) + "1" + String(repeating:"}",count:40)] {
            XCTAssertThrowsError(try DisplayMath.typeset(source,sizeSP:size,metrics:m),source)
        }
    }
}
