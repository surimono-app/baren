import BarenParagraph
import XCTest
@testable import BarenCore

final class ColumnGlueAdjustmentTests: XCTestCase {
    func testColumnUsesTheSameStoredGlueRatioAsTheLine() throws {
        // At the first two half-sp boundaries, changing the order of the
        // multiplication and division moves the middle rule in opposite
        // directions. The final displacement must still equal the delta.
        let cases: [(Int64, Int64, Int64, Int64)] = [(22, 11, 15, 7), (22, 15, 11, 8), (98, 49, 1, 1)]
        for (available, prefix, delta, middle) in cases {
            for sign: Int64 in [1, -1] {
                let flex = PageFlex(stretch: available, shrink: available)
                let set = PageGlueSet(delta: sign * delta, flex: flex)
                let offset = set.offset(PageFlex(stretch: prefix, shrink: prefix))
                XCTAssertEqual(offset, sign * middle)
                XCTAssertEqual(set.offset(flex), sign * delta)
                let glue = TeXGlue(stretch: .init(amountSP: prefix), shrink: .init(amountSP: prefix))
                var total = LineElasticity()
                total.add(TeXGlue(stretch: .init(amountSP: available), shrink: .init(amountSP: available)))
                var line = LineGlueAdjustment(shortfallSP: sign * delta, elasticity: total)
                XCTAssertEqual(try line.width(of: glue), offset)
            }
        }
    }

    func testColumnExhaustsNormalShrinkAndBoundsCumulativeMovement() {
        let shrink = PageGlueSet(delta: -8, flex: PageFlex(shrink: -2))
        XCTAssertEqual(shrink.offset(PageFlex(shrink: 3)), -3)
        let set = PageGlueSet(delta: 15, flex: PageFlex(stretch: 50, fil: 22))
        XCTAssertEqual(set.offset(PageFlex(stretch: 20, fil: 11)), 7)
        let large = PageGlueSet(delta: 2, flex: PageFlex(stretch: 1))
        XCTAssertEqual(large.offset(PageFlex(stretch: 700_000_000)), 1_000_000_000)
        XCTAssertEqual(large.offset(PageFlex(stretch: -700_000_000)), -1_000_000_000)
        XCTAssertEqual(PageGlueSet(delta: 10, flex: PageFlex()).offset(PageFlex(stretch: 11)), 0)
    }

    func testLineRecoversTheFullSumAfterALimitedMovement() throws {
        let first = TeXGlue(widthSP: 3, stretch: .init(amountSP: 700_000_000))
        let second = TeXGlue(widthSP: 7, stretch: .init(amountSP: -699_999_999))
        var total = LineElasticity()
        total.add(first)
        total.add(second)
        var line = LineGlueAdjustment(shortfallSP: 2, elasticity: total)
        XCTAssertEqual(try line.width(of: first), 1_000_000_003)
        XCTAssertEqual(try line.width(of: second), 7 + 2 - 1_000_000_000)
    }

    func testFirstBoxOnlyReducesNaturalWidth() throws {
        let skip = TeXGlue(widthSP: 10, stretch: .init(amountSP: 6, order: 3), shrink: .init(amountSP: 2))
        for (height, expected): (Int64, Int64) in [(0, 10), (3, 7), (10, 0), (12, 0), (-2, 12)] {
            let adjusted = skip.adjustedForFirstBox(height: height)
            XCTAssertEqual(adjusted, TeXGlue(widthSP: expected, stretch: skip.stretch, shrink: skip.shrink))
            var flex = PageFlex()
            try flex.add(adjusted)
            XCTAssertEqual(flex, PageFlex(filll: 6, shrink: 2))
        }
        XCTAssertEqual(TeXGlue(widthSP: -3).adjustedForFirstBox(height: -5).widthSP, 2)
    }

    func testZeroWidthTopSkipStillRequiresPageShrinkValidation() {
        let skip = TeXGlue(widthSP: 10, shrink: .init(amountSP: 1, order: 1))
        let adjusted = skip.adjustedForFirstBox(height: 12)
        XCTAssertEqual(adjusted, TeXGlue(shrink: skip.shrink))
        var flex = PageFlex()
        XCTAssertThrowsError(try flex.add(adjusted))
    }

    private func box(_ start: PageCut, _ flex: PageFlex) -> PageBox {
        PageBox(start: start, baseline: 100, height: 10, depth: 2, cumulativeFlex: flex, widthContribution: 90)
    }

    private func rule(special: PageFlex? = nil, write: Int? = nil) -> PageRule {
        var rule = PageRule(xSP: 5, ySP: 100, widthSP: 3, heightSP: 4)
        rule.positionedSpecialVerticalFlex = special
        rule.deferredIO = write
        return rule
    }

    func testMovesBodyThroughTheCutAndUsesEachVerticalNodesOwnPrefix() {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        let run = GlyphRun(text: "A", xSP: 5, ySP: 100, sizeSP: 10, advanceSP: 7, role: "body", link: nil, source: nil)
        // Keep one header and one unselected box on either side of the body.
        page.runs = Array(repeating: run, count: 4)
        page.anchors = (0..<4).map { PageAnchor(id: String($0), xSP: 5, ySP: 100) }
        page.rules = [rule(special: PageFlex()), rule(write: 7), rule(), rule(special: PageFlex(stretch: 2)),
                      rule(write: 8), rule(write: 9), rule(), rule(write: 10)]
        let a = PageCut(runs: 1, rules: 2, anchors: 1)
        let b = PageCut(boxes: 1, runs: 2, rules: 4, anchors: 2)
        let cut = PageCut(boxes: 2, runs: 3, rules: 6, anchors: 3)
        let boxes = [box(a, PageFlex(stretch: 1)), box(b, PageFlex(stretch: 4)), box(cut, PageFlex(stretch: 5))]
        let adjust = ColumnGlueAdjustment(top: 3, beforeBody: PageFlex(stretch: 1),
                                          set: PageGlueSet(delta: 50, flex: PageFlex(stretch: 5)))
        adjust.apply(to: &page, after: PageCut(runs: 1, rules: 1, anchors: 1), through: cut, boxes: boxes,
                     verticalIOFlex: [7: PageFlex(), 8: PageFlex(stretch: 3), 10: PageFlex(stretch: 5)])

        XCTAssertEqual(page.runs.map(\.ySP), [100, 123, 153, 100])
        XCTAssertEqual(page.anchors.map(\.ySP), page.runs.map(\.ySP))
        // Write 9 has no vertical prefix and therefore belongs to box B.
        XCTAssertEqual(page.rules.map(\.ySP), [100, 113, 123, 133, 143, 153, 100, 100])
        XCTAssertEqual(page.rules[3].positionedSpecialVerticalFlex?.stretch, 2)
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 8, 9, 10])
    }

    func testSavePositionAfterTrailingGlueUsesTheWholeStretchAtTheCut() {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        var save = rule(write: 45)
        save.savesPosition = true
        page.rules = [rule(), save, rule(special: PageFlex(fil: 8))]
        let adjust = ColumnGlueAdjustment(top: 2, beforeBody: PageFlex(fil: 1),
                                          set: PageGlueSet(delta: 40, flex: PageFlex(fil: 8)))
        adjust.apply(to: &page, after: PageCut(), through: PageCut(boxes: 1, rules: 2),
                     boxes: [box(PageCut(), PageFlex(fil: 3))], verticalIOFlex: [45: PageFlex(fil: 7)])
        XCTAssertEqual(page.rules.map(\.ySP), [122, 142, 100])
        XCTAssertTrue(page.rules[1].savesPosition)
    }

    func testZeroBodyMovementDoesNotSuppressIndependentPositions() {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        page.rules = [rule(), rule(special: PageFlex(shrink: 7))]
        let adjust = ColumnGlueAdjustment(top: 4, beforeBody: PageFlex(shrink: 1),
                                          set: PageGlueSet(delta: -30, flex: PageFlex(shrink: 10)))
        adjust.apply(to: &page, after: PageCut(), through: PageCut(boxes: 1, rules: 2),
                     boxes: [box(PageCut(), PageFlex(shrink: 3))], verticalIOFlex: [:])
        XCTAssertEqual(page.rules.map(\.ySP), [100, 96])
    }

    func testTopSkipAloneMovesAWriteBeforeAnyBox() {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        page.rules = [rule(), rule(write: 4)]
        let adjust = ColumnGlueAdjustment(top: -11, beforeBody: PageFlex(),
                                          set: PageGlueSet(delta: 0, flex: PageFlex()))
        adjust.apply(to: &page, after: PageCut(), through: PageCut(rules: 2), boxes: [], verticalIOFlex: [4: PageFlex()])
        XCTAssertEqual(page.rules.map(\.ySP), [100, 89])
    }
}

// Use the same class setup as the other vertical page tests.
extension BottomFloatDepthTests {
    func testColumnRatioMovesTheMiddleRuleByTheDVIReferenceAmount() throws {
        // article.cls, DVI output. The three 10pt boxes and two 5pt
        // skips leave just a few scaled points to stretch or shrink.
        // Large opposite components cancel. TeX bounds the movement
        // of the middle box, then uses the full sum for the last box.
        let cases: [(Int, Int, Int, Int64)] = [
            (22, 11, 15, 7), (22, 15, 11, 8), (98, 49, 1, 1),
            (1, 1_050_000_000, 1, 1_000_000_000), (1, -1_050_000_000, 1, -1_000_000_000),
            (1, 700_000_000, 2, 1_000_000_000)
        ]
        for (available, prefix, delta, middle) in cases {
            for sign in [1, -1] where sign > 0 || delta <= available {
                let part = sign == 1 ? "plus" : "minus"
                let setup = #"\textheight=\#(40 * 65_536 + sign * delta)sp\relax\flushbottom"#
                let body = #"""
                \nointerlineskip\hbox{\vrule width1pt height10pt\relax X}
                \penalty10000\vskip5pt \#(part)\#(prefix)sp\relax
                \nointerlineskip\hbox{\vrule width2pt height10pt\relax X}
                \penalty10000\vskip5pt \#(part)\#(available - prefix)sp\relax
                \nointerlineskip\hbox{\vrule width3pt height10pt\relax X}
                \penalty-10000\relax
                """#
                let doc = try compile(body, pageSetup: setup)
                XCTAssertEqual(doc.pages.count, 1)
                let page = try XCTUnwrap(doc.pages.first)
                let expected = [Int64(8_865_055), 9_848_095 + Int64(sign) * middle,
                                10_831_135 + Int64(sign * delta)]
                XCTAssertEqual(page.runs.map(\.ySP), expected)
                XCTAssertEqual(page.rules.map(\.ySP), expected.map { $0 - 655_360 })
            }
        }
    }
}
