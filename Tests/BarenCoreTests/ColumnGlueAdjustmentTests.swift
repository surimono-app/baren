import XCTest
@testable import BarenCore

final class ColumnGlueAdjustmentTests: XCTestCase {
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

    func testMovesBodyThroughTheCutAndUsesEachVerticalNodesOwnPrefix() throws {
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
        try adjust.apply(to: &page, after: PageCut(runs: 1, rules: 1, anchors: 1), through: cut, boxes: boxes,
                         verticalIOFlex: [7: PageFlex(), 8: PageFlex(stretch: 3), 10: PageFlex(stretch: 5)])

        XCTAssertEqual(page.runs.map(\.ySP), [100, 123, 153, 100])
        XCTAssertEqual(page.anchors.map(\.ySP), page.runs.map(\.ySP))
        // Write 9 has no vertical prefix and therefore belongs to box B.
        XCTAssertEqual(page.rules.map(\.ySP), [100, 113, 123, 133, 143, 153, 100, 100])
        XCTAssertEqual(page.rules[3].positionedSpecialVerticalFlex?.stretch, 2)
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 8, 9, 10])
    }

    func testSavePositionAfterTrailingGlueUsesTheWholeStretchAtTheCut() throws {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        var save = rule(write: 45)
        save.savesPosition = true
        page.rules = [rule(), save, rule(special: PageFlex(fil: 8))]
        let adjust = ColumnGlueAdjustment(top: 2, beforeBody: PageFlex(fil: 1),
                                          set: PageGlueSet(delta: 40, flex: PageFlex(fil: 8)))
        try adjust.apply(to: &page, after: PageCut(), through: PageCut(boxes: 1, rules: 2),
                         boxes: [box(PageCut(), PageFlex(fil: 3))], verticalIOFlex: [45: PageFlex(fil: 7)])
        XCTAssertEqual(page.rules.map(\.ySP), [122, 142, 100])
        XCTAssertTrue(page.rules[1].savesPosition)
    }

    func testZeroBodyMovementDoesNotSuppressIndependentPositions() throws {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        page.rules = [rule(), rule(special: PageFlex(shrink: 7))]
        let adjust = ColumnGlueAdjustment(top: 4, beforeBody: PageFlex(shrink: 1),
                                          set: PageGlueSet(delta: -30, flex: PageFlex(shrink: 10)))
        try adjust.apply(to: &page, after: PageCut(), through: PageCut(boxes: 1, rules: 2),
                         boxes: [box(PageCut(), PageFlex(shrink: 3))], verticalIOFlex: [:])
        XCTAssertEqual(page.rules.map(\.ySP), [100, 96])
    }

    func testTopSkipAloneMovesAWriteBeforeAnyBox() throws {
        var page = BarenPage(widthSP: 800, heightSP: 900)
        page.rules = [rule(), rule(write: 4)]
        let adjust = ColumnGlueAdjustment(top: -11, beforeBody: PageFlex(),
                                          set: PageGlueSet(delta: 0, flex: PageFlex()))
        try adjust.apply(to: &page, after: PageCut(), through: PageCut(rules: 2), boxes: [], verticalIOFlex: [4: PageFlex()])
        XCTAssertEqual(page.rules.map(\.ySP), [100, 89])
    }
}
