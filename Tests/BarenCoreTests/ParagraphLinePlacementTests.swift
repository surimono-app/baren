import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLinePlacementTests: XCTestCase {
    private let point = SourcePoint(file: "positions.tex", line: 2, column: 1)
    private let size = 10 * scaledPointsPerPoint
    private let glue = TeXGlue(widthSP: 2, stretch: .init(amountSP: 1))

    private func elasticity() -> LineElasticity {
        var elasticity = LineElasticity()
        for _ in 0..<3 { elasticity.add(glue) }
        return elasticity
    }

    private func gap() -> ParagraphWord {
        var word = ParagraphWord()
        word.gapBefore = glue.widthSP
        word.gapStretch = glue.stretch.amountSP
        return word
    }

    func testLeftSkipBoundaryAndFragmentShareOneRoundingRemainder() throws {
        // Three 2 sp spaces share 2 spare sp. Cumulative rounding moves them
        // by 1, 0, 1. A new rounding sequence per word would yield 1, 1, 1.
        let adjustment = LineGlueAdjustment(shortfallSP: 2, elasticity: elasticity())
        let line = ParagraphLinePlan.Line(range: 0..<2, measure: nil, adjustment: adjustment, margins: nil)
        var pen = try ParagraphLinePlacement(line: line, origin: 10, leftSkip: glue)
        XCTAssertEqual(pen.x, 13)
        try pen.addSpace(before: gap())
        XCTAssertEqual(pen.x, 15)
        let fragment = Fragment(flexGlue: glue, text: "", source: point, link: nil, size: size, width: 2)
        let placed = try pen.place(fragment, height: 0, depth: 0)
        XCTAssertEqual(placed.x, 15)
        XCTAssertEqual(placed.width, 3)
        XCTAssertEqual(placed.fragment.width, 2)
        XCTAssertEqual(pen.x, 18)
        XCTAssertEqual(try pen.endPosition(final: true, settings: LineBreakSettings()), 18)
    }

    func testInlineMathSharesRoundingWithBothSurroundingSpaces() throws {
        var box = MathBox(widthSP: 11)
        box.appendMathSpace(glue, collect: true)
        box.addRule(MathRule(xSP: 13, ySP: -3, widthSP: 1, heightSP: 3))
        box.appendMathSpace(glue, collect: true)
        let formula = Fragment(formula: InlineFormula(box, surround: 0),
                               text: "", source: point, link: nil, size: size, width: box.widthSP)
        var all = elasticity()
        all.add(glue)
        for adjust in [false, true] {
            // The second of four identical spaces receives the only spare
            // scaled point. It is the first space inside the formula.
            let adjustment = adjust ? LineGlueAdjustment(shortfallSP: 1, elasticity: all) : nil
            let line = ParagraphLinePlan.Line(range: 0..<3, measure: nil, adjustment: adjustment, margins: nil)
            var pen = try ParagraphLinePlacement(line: line, origin: 0, leftSkip: TeXGlue())
            try pen.addSpace(before: gap())
            let placed = try pen.place(formula, height: 3, depth: 0)
            let packed = try XCTUnwrap(placed.fragment.formula?.box)
            XCTAssertEqual(placed.x, 2)
            XCTAssertEqual(placed.width, adjust ? 16 : 15)
            XCTAssertEqual(packed.rules.first?.xSP, adjust ? 14 : 13)
            XCTAssertEqual(packed.inlineGlues.count, adjust ? 0 : 2)
            try pen.addSpace(before: gap())
            XCTAssertEqual(pen.x, adjust ? 20 : 19)
        }
    }

    func testSeparateBoundaryUsesOriginalRatioWhenMarginsRepackTheLine() throws {
        let margins = RomanMarginPacking(left: 0, right: 0, shortfall: 0, elasticity: elasticity())
        let line = ParagraphLinePlan.Line(range: 0..<2, measure: nil,
            adjustment: LineGlueAdjustment(shortfallSP: 2, elasticity: elasticity()), margins: margins)
        var pen = try ParagraphLinePlacement(line: line, origin: 0, leftSkip: glue)
        var word = gap()
        word.independentlyRoundedJapaneseGlue = true
        word.additionalLeading = [glue]
        try pen.addSpace(before: word)
        XCTAssertEqual(pen.x, 2 + 3 + 2)
    }

    func testIndependentlyRoundedBoundaryDoesNotResetFollowingSpaces() throws {
        let line = ParagraphLinePlan.Line(range: 0..<2, measure: nil,
            adjustment: LineGlueAdjustment(shortfallSP: 2, elasticity: elasticity()), margins: nil)
        var pen = try ParagraphLinePlacement(line: line, origin: 0, leftSkip: glue)
        var word = gap()
        word.independentlyRoundedJapaneseGlue = true
        word.additionalLeading = [glue]
        try pen.addSpace(before: word)
        XCTAssertEqual(pen.x, 3 + 3 + 2)
        try pen.addSpace(before: gap())
        XCTAssertEqual(pen.x, 11)
    }

    func testProtrusionUsesPackedElasticityAndOnlyTheFinalLineGetsFill() throws {
        let margins = RomanMarginPacking(left: 5, right: 7, shortfall: 2, elasticity: elasticity())
        let line = ParagraphLinePlan.Line(range: 0..<2, measure: nil,
            adjustment: LineGlueAdjustment(shortfallSP: 0, elasticity: elasticity()), margins: margins)
        let pen = try ParagraphLinePlacement(line: line, origin: 30, leftSkip: glue)
        XCTAssertEqual(pen.x, 28)
        var settings = LineBreakSettings()
        settings.lastLineFill = glue
        settings.right = glue
        XCTAssertEqual(try pen.endPosition(final: false, settings: settings), 23)
        XCTAssertEqual(try pen.endPosition(final: true, settings: settings), 26)
        XCTAssertEqual(pen.x, 28)
    }

    func testRaggedCenteringAndRunningRulePreserveUnpackedMaterial() throws {
        let line = ParagraphLinePlan.Line(range: 0..<1, measure: nil, adjustment: nil, margins: nil)
        var pen = try ParagraphLinePlacement(line: line, origin: 10, leftSkip: glue)
        pen.center(naturalWidth: 17, in: 22)
        var rule = Fragment(text: "", source: point, link: nil, size: size, width: 6)
        rule.verticalRule = (height: nil, depth: 2)
        let placed = try pen.place(rule, height: 7, depth: 4)
        XCTAssertEqual(placed.x, 13)
        let ink = try XCTUnwrap(placed.fragment.formula?.box.rules.first)
        XCTAssertEqual(ink.ySP, -7)
        XCTAssertEqual(ink.heightSP, 9)
        XCTAssertNil(placed.fragment.verticalRule)
        pen.addHyphen(Fragment(text: "-", source: point, link: nil, size: size, width: 11))
        XCTAssertEqual(pen.x, 30)
    }
}
