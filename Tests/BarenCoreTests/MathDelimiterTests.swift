import Foundation
import XCTest
@testable import BarenCore

final class MathDelimiterTests: XCTestCase {
    private func math(_ source: String, parameters: MathParameters = .init(usesComputerModern: true)) throws -> MathBox {
        let metrics = try TeXFontMetrics(data: Baren.resource("barenroman", "tfm"))
        return try DisplayMath.typeset(source, sizeSP: 655360, metrics: metrics, parameters: parameters)
    }

    // These box dimensions and raw slot positions were captured independently
    // from pdfTeX DVI for Tests/Fixtures/math-delimiters/reference.tex.
    func testIndexedRootUsesSmallRomanAndRoundsClearanceToOneSp() throws {
        let square = try math(#"\sqrt{x}"#)
        XCTAssertEqual([square.widthSP, square.ascentSP, square.descentSP], [920691, 556461, 125111])
        XCTAssertEqual(square.runs.map(\.texFont), ["cmsy10", "cmmi10"])
        XCTAssertEqual(square.runs.map(\.texSlot), [112, 120])
        XCTAssertEqual(square.rules, [MathRule(xSP: 546135, ySP: 26213 - 556461, widthSP: 374556, heightSP: 26213)])
        let cube = try math(#"\root 3\of{x}"#)
        let alternate = try math(#"\sqrt[3]{x}"#)
        XCTAssertEqual(cube.runs, alternate.runs)
        XCTAssertEqual(cube.rules, alternate.rules)
        XCTAssertEqual(cube.widthSP, 961659)
        XCTAssertEqual(cube.runs.map(\.xSP), [182040, 40968, 587103])
        XCTAssertEqual(cube.runs.map(\.ySP), [297649 - 556461, 52426 - 556461, 0])
        XCTAssertEqual(cube.runs.map(\.texFont), ["cmr5", "cmsy10", "cmmi10"])
    }

    func testTallBraceUsesActualTFMRecipeAndOnlyOneSemanticCharacter() throws {
        let bracket = try math(#"\left\{x\vrule width0pt height47pt depth23pt\right\}"#)
        XCTAssertEqual([bracket.widthSP, bracket.ascentSP, bracket.descentSP], [1539642, 3080192, 2588700])
        XCTAssertEqual(bracket.runs.map(\.text).joined(), "{x}")
        XCTAssertEqual(bracket.rules.count, 0)
        guard let center = bracket.runs.firstIndex(where: { $0.text == "x" }) else { return XCTFail("Missing center") }
        let left = Array(bracket.runs[..<center])
        XCTAssertEqual(left.first?.texSlot, 56)
        XCTAssertEqual(left.last?.texSlot, 58)
        XCTAssertEqual(left.filter { $0.texSlot == 60 }.count, 1)
        XCTAssertTrue(left.allSatisfy { $0.texFont == "cmex10" })
        XCTAssertEqual(left.map(\.ySP), left.map(\.ySP).sorted())
        XCTAssertEqual(left.first?.ySP, 163812 - 3080192)
    }

    func testStackedAndSideLimitsUseDifferentPaintOrdersAndSlots() throws {
        let display = try math(#"\sum_{i=1}^{n}"#)
        let text = try math(#"\textstyle\sum_{i=1}^{n}"#)
        XCTAssertEqual(display.runs.map(\.text).joined(), "n∑i=1")
        XCTAssertEqual(text.runs.map(\.text).joined(), "∑ni=1")
        XCTAssertEqual(display.runs.first { $0.text == "∑" }?.texSlot, 88)
        XCTAssertEqual(text.runs.first { $0.text == "∑" }?.texSlot, 80)
        XCTAssertGreaterThan(display.ascentSP, text.ascentSP)
        XCTAssertGreaterThan(display.descentSP, text.descentSP)
    }

    func testAccentSkewAndCombiningTextRemainSeparateFromThePaintedSlot() throws {
        let accent = try math(#"\hat{f}_i"#)
        XCTAssertEqual(accent.runs.map(\.text), ["", "f\u{0302}", "i"])
        XCTAssertEqual(accent.runs[0].texSlot, 94)
        let greek = try math(#"\hat{\beta}"#)
        let numeric = try math(#"\mathaccent"705E \mathchar"010C"#)
        XCTAssertEqual(greek.runs, numeric.runs)
        XCTAssertEqual(greek.runs.last?.text, "β\u{0302}")
    }

    func testSoleBracedAccentKeepsItsNucleusWhenScriptsAttach() throws {
        let grouped = try math(#"{\bar{Z}}_{\sqrt[3]{\Gamma}}^{\left\lfloor d\right.}"#)
        let direct = try math(#"\bar{Z}_{\sqrt[3]{\Gamma}}^{\left\lfloor d\right.}"#)
        XCTAssertEqual([grouped.widthSP, grouped.ascentSP, grouped.descentSP], [1308553, 684486, 369888])
        XCTAssertEqual(grouped.runs, direct.runs)
        XCTAssertEqual(grouped.rules, direct.rules)
        XCTAssertThrowsError(try math(#"{\bar{x}_i}_j"#))
    }

    func testLogicalPaintOrderIncludesOverbarsAndEmbeddedRules() throws {
        let nested = try math(#"\sqrt{\overline{x}\vrule width1pt height1pt depth0pt}"#)
        XCTAssertEqual(nested.paintOrder.map(\.kind), ["run", "rule", "rule", "run", "rule"])
        XCTAssertEqual(nested.paintOrder.map(\.index), [0, 0, 1, 1, 2])
    }

    func testAlternateStockBaseSizeReportsTheUnsupportedMathProfile() throws {
        let metrics = try TeXFontMetrics(data: Baren.resource("barenroman", "tfm"))
        XCTAssertThrowsError(try DisplayMath.typeset("x", sizeSP: 13 * 65536, metrics: metrics,
                                                     parameters: .init(usesComputerModern: true))) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported Computer Modern math base size"))
        }
    }

    func testMalformedNestingUnknownFamilyAndExcessiveRecipesReportErrors() throws {
        for source in [#"\left(x"#, #"\right)y"#, #"\sqrt[3{x}"#, #"\root a{x}"#,
                       #"\left\unknown x\right)"#, #"\radical"F01301{x}"#, #"\mathchar"100705E"#, #"\mathaccent"100705E x"#,
                       #"\left(x\vrule width0pt height16000pt depth12000pt\right)"#] {
            XCTAssertThrowsError(try math(source), source)
        }
    }

    func testNumericDelimiterAndNullAdvance() throws {
        let named = try math(#"\left\{x\right."#)
        let coded = try math(#"\left\delimiter"4266308 x\right."#)
        XCTAssertEqual(coded.runs, named.runs)
        XCTAssertEqual(coded.widthSP, named.widthSP)
        let noSpace = try math(#"\left\{x\right."#, parameters: .init(nullDelimiterSpaceSP: 0, usesComputerModern: true))
        XCTAssertEqual(named.widthSP - noSpace.widthSP, 78643)
    }

    func testFreshJobsAndGroupsRestoreDelimiterParameters() throws {
        let main = #"\documentclass{baren}\begin{document}\message{D=\number\delimiterfactor,\number\delimitershortfall}{\delimiterfactor=300\relax\delimitershortfall=7pt\message{D=\number\delimiterfactor,\number\delimitershortfall}}\message{D=\number\delimiterfactor,\number\delimitershortfall}X\end{document}"#
        for _ in 0..<2 {
            let doc = try Baren.compile(entry: "a.tex", files: ["a.tex": main])
            XCTAssertEqual(doc.messages, ["D=901,327680","D=300,458752","D=901,327680"])
        }
    }

    func testVerticalArrowsUseRelationSpacingAndExtensibleRecipes() throws {
        let fixed = try math(#"a\uparrow b\downarrow c\updownarrow d"#)
        XCTAssertEqual(fixed.runs.map(\.texSlot), [97, 34, 98, 35, 99, 108, 100])
        XCTAssertEqual(fixed.runs.map(\.xSP), [0, 528456, 1038177, 1501475, 2011196, 2476847, 2986568])
        let pairs = [("uparrow", "downarrow", "↑x↓", [120, 121]),
                     ("Uparrow", "Downarrow", "⇑x⇓", [126, 127]),
                     ("updownarrow", "Updownarrow", "↕x⇕", [120, 127])]
        for (left, right, text, ends) in pairs {
            let tall = try math(#"\left\\#(left) x\vrule width0pt height47pt depth23pt\right\\#(right)"#)
            XCTAssertEqual(tall.runs.map(\.text).joined(), text)
            let pieces = tall.runs.filter { $0.texFont == "cmex10" }.compactMap(\.texSlot)
            XCTAssertGreaterThan(pieces.count, 4)
            XCTAssertEqual(pieces.first.map(Int.init), ends.first)
            XCTAssertEqual(pieces.last.map(Int.init), ends.last)
        }
    }

    func testBracketNamesMatchLiteralDelimitersWithoutTheFormat() throws {
        let named = try math(#"\left\lbrack\frac{a}{b}\right\rbrack"#)
        let literal = try math(#"\left[\frac{a}{b}\right]"#)
        XCTAssertEqual(named.runs, literal.runs)
        XCTAssertEqual(named.rules, literal.rules)
        XCTAssertEqual(named.widthSP, literal.widthSP)
    }

    func testOperatorCenteringDistinguishesAnOrdinaryNucleusFromABracedBinaryList() throws {
        // Reference DVI, math-operator-nuclei/nucleus.tex. The raw dot has
        // negative depth. Only the unbraced character is centered on the axis.
        let list = try math(#"\textstyle\mathop{\cdot}\limits^2"#)
        let bare = try math(#"\textstyle\mathop\cdot\limits^2"#)
        XCTAssertEqual(list.runs.map(\.texSlot), [50, 1])
        XCTAssertEqual(list.runs.map(\.ySP), [-422342, 0])
        XCTAssertEqual(bare.runs.map(\.ySP), [-440546, -18204])
        XCTAssertEqual(list.widthSP, bare.widthSP)
        let grouped = try math(#"\mathop{{a}}\limits^3"#)
        let simple = try math(#"\mathop a\limits^3"#)
        XCTAssertEqual(grouped.runs, simple.runs)
    }

    func testOnlyAnOrdinaryUnscriptedSingletonCanCollapseToAMathCharacter() {
        let plus = MathItem.glyph(43)
        let digit = MathItem.glyph(48)
        let ordinary = MathItem.group([.group([digit])])
        XCTAssertTrue(ordinary.singleGlyph)
        XCTAssertNotNil(ordinary.mathCharacter(includingScripts: false))
        for item in [MathItem.group([plus]), .group([.group([plus])]), .group([plus, digit]),
                     .group([.scripts(digit, upper: digit, lower: nil)])] {
            XCTAssertFalse(item.singleGlyph)
            XCTAssertNil(item.mathCharacter(includingScripts: true))
        }
    }

    func testSetDifferenceKeepsItsBinaryClassAndExtractionText() throws {
        let difference = try math(#"A\setminus B"#)
        let slot = try math(#"A\mathchar"226E B"#)
        XCTAssertEqual(difference.runs, slot.runs)
        XCTAssertEqual(difference.widthSP, slot.widthSP)
        XCTAssertEqual(difference.runs.map(\.text), ["A", "∖", "B"])
        XCTAssertEqual(difference.runs[1].texFont, "cmsy10")
        XCTAssertEqual(difference.runs[1].texSlot, 110)
        XCTAssertGreaterThan(difference.widthSP, try math(#"A{\setminus}B"#).widthSP)
    }

    func testSharedBinaryAndRelationSlotsHaveStableText() throws {
        let symbols = try math(#"\land\wedge\lor\vee\ni\owns\bigtriangleup\varbigtriangleup"#)
        XCTAssertEqual(symbols.runs.map(\.text).joined(), "∧∧∨∨∋∋△△")
        let harpoons = try math(#"\leftharpoonup\leftharpoondown\rightharpoonup\rightharpoondown"#)
        XCTAssertEqual(harpoons.runs.map(\.text).joined(), "↼↽⇀⇁")
        XCTAssertEqual(harpoons.runs.map(\.texSlot), [40, 41, 42, 43])
        XCTAssertTrue(harpoons.runs.allSatisfy { $0.texFont == "cmmi10" })
    }
}
