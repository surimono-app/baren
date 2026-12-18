import XCTest
@testable import BarenCore

final class CarriedColumnPlacementTests: XCTestCase {
    private func run(_ text: String, x: Int64) -> GlyphRun {
        GlyphRun(text: text, xSP: x, ySP: 125, sizeSP: 10, advanceSP: 4, role: "body", link: nil, source: nil)
    }

    private func io(_ id: Int) -> PageRule {
        PageRule(xSP: 7, ySP: 130, widthSP: 0, heightSP: 0, deferredIO: id)
    }

    func testLeadingSpecialAndWriteLoseOnlyTheirDiscardedSpace() throws {
        let old = PageFlex(stretch: 12, fil: 3, shrink: 7)
        let extra = PageFlex(stretch: 3, fill: 5, filll: 1, shrink: 2)
        var special = PageRule(xSP: 6, ySP: 118, widthSP: 0, heightSP: 0)
        special.positionedSpecialVerticalFlex = old + extra
        var page = BarenPage(widthSP: 50, heightSP: 200)
        page.runs = [run("A", x: 8), run("B", x: 9)]
        page.rules = [io(1), special, io(2), io(3), special, io(4)]
        page.anchors = [PageAnchor(id: "b", xSP: 9, ySP: 125)]
        page.paintOrder = [PaintStep(kind: "run", index: 0), PaintStep(kind: "rule", index: 0)]
            + (1...5).map { PaintStep(kind: "rule", index: $0) } + [PaintStep(kind: "run", index: 1)]
        var marks: [ColumnMark]?
        var writes: [Int]? = [1, 2, 3, 4]
        let cut = PageCut(boxes: 1, runs: 1, rules: 1, painted: 2, writes: 1, nativeNodes: 1)
        let start = PageCut(boxes: 1, runs: 1, rules: 4, painted: 5, writes: 3, nativeNodes: 3)
        let boxes = [
            PageBox(start: PageCut(), baseline: 12, height: 8, depth: 0, cumulativeFlex: PageFlex(), widthContribution: 7),
            PageBox(start: start, baseline: 125, height: 8, depth: 0, cumulativeFlex: old, widthContribution: 7)
        ]
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: cut, boxes: boxes, history: PageBreakHistory(), nativeLines: [],
            nativeNodes: [.emptyVBox, .emptyWrite, .emptyWrite])
        let new = PageFlex(stretch: 2, fil: 1, shrink: 3)
        var reads = 0
        func topFlex() -> PageFlex { reads += 1; return new }
        let placement = CarriedColumnPlacement(suffix, dx: 20, dy: -95, originY: 10, topFlex: topFlex())
        var next = BarenPage(widthSP: 50, heightSP: 200)
        next.runs = [run("H", x: 20)]
        var flex = [2: old, 4: old + extra]
        placement.appendPaint(to: &next, verticalIOFlex: &flex)
        XCTAssertEqual(next.runs.map(\.xSP), [20, 29])
        XCTAssertEqual(next.anchors.first?.xSP, 29)
        XCTAssertEqual(next.anchors.first?.ySP, 30)
        XCTAssertEqual(next.rules.map(\.xSP), [26, 27, 27, 26, 27])
        // The third rule has no vertical prefix. It moves with the box.
        XCTAssertEqual(next.rules.map(\.ySP), [10, 10, 35, 23, 35])
        let after = PageFlex(stretch: 5, fil: 1, fill: 5, filll: 1, shrink: 5)
        XCTAssertEqual(next.rules[0].positionedSpecialVerticalFlex, PageFlex())
        XCTAssertEqual(next.rules[3].positionedSpecialVerticalFlex, after)
        XCTAssertEqual(flex[2], PageFlex())
        XCTAssertNil(flex[3])
        XCTAssertEqual(flex[4], after)
        XCTAssertEqual(next.paintOrder?.map(\.kind), ["run", "rule", "rule", "rule", "rule", "rule", "run"])
        XCTAssertEqual(next.paintOrder?.map(\.index), [0, 0, 1, 2, 3, 4, 1])

        var moved: [PageBox] = []
        placement.appendBoxes(to: &moved, prefix: PageCut(runs: 1, painted: 1), nativePrefixDelta: -1)
        let box = try XCTUnwrap(moved.first)
        XCTAssertEqual(box.baseline, 30)
        XCTAssertEqual(box.start.rules, 3)
        XCTAssertEqual(box.start.runs, 1)
        XCTAssertEqual(box.start.painted, 4)
        XCTAssertEqual(box.start.nativeNodes, 1)
        XCTAssertEqual(box.cumulativeFlex, new)
        XCTAssertEqual(reads, 1)
    }

    func testOneFlexRecordMovesOnceEvenIfTwoMarkersReferenceIt() throws {
        var page = BarenPage(widthSP: 50, heightSP: 200)
        page.rules = [io(7), io(7)]
        var marks: [ColumnMark]?
        var writes: [Int]? = [7, 7]
        let box = PageBox(start: PageCut(), baseline: 15, height: 8, depth: 2,
                          cumulativeFlex: PageFlex(stretch: 9), widthContribution: 5)
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(boxes: 1), boxes: [box, box], history: PageBreakHistory(),
            nativeLines: [], nativeNodes: [])
        let placement = CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10,
                                                topFlex: PageFlex(stretch: 1))
        var flex = [7: PageFlex(stretch: 10)]
        placement.appendPaint(to: &page, verticalIOFlex: &flex)
        XCTAssertEqual(flex[7], PageFlex(stretch: 2))
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 7])
        XCTAssertEqual(page.rules.map(\.ySP), [147, 147])
        XCTAssertEqual(suffix.writes, [7, 7])
    }

    func testLeadingWriteKeepsItsZeroPrefixWhenReferencedAgainAfterTheBox() throws {
        for hasSpecial in [false, true] {
            var page = BarenPage(widthSP: 50, heightSP: 200)
            page.rules = [io(7), io(7)]
            if hasSpecial { page.rules[0].positionedSpecialVerticalFlex = PageFlex(shrink: 6) }
            var marks: [ColumnMark]?
            var writes: [Int]? = [7, 7]
            let box = PageBox(start: PageCut(rules: 1), baseline: 15, height: 8, depth: 2,
                              cumulativeFlex: PageFlex(stretch: 9), widthContribution: 5)
            let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
                after: PageCut(boxes: 1), boxes: [box, box], history: PageBreakHistory(),
                nativeLines: [], nativeNodes: [])
            let placement = CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10,
                                                    topFlex: PageFlex(stretch: 1))
            var flex = [7: PageFlex(stretch: 10)]
            placement.appendPaint(to: &page, verticalIOFlex: &flex)
            XCTAssertEqual(flex[7], PageFlex())
            XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 7])
            XCTAssertEqual(page.rules.map(\.ySP), [10, 147])
            XCTAssertEqual(page.rules[0].positionedSpecialVerticalFlex, hasSpecial ? PageFlex() : nil)
        }
    }

    func testBreakBeforeTopskipDoesNotReadNewGlue() throws {
        var page = BarenPage(widthSP: 50, heightSP: 200)
        var marks: [ColumnMark]?
        var writes: [Int]?
        let box = PageBox(start: PageCut(), baseline: 15, height: 8, depth: 2,
                          cumulativeFlex: PageFlex(filll: 3, shrink: 8), widthContribution: 5)
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(), boxes: [box], history: PageBreakHistory(), nativeLines: [], nativeNodes: [])
        func unexpected() throws -> PageFlex { throw BarenError("Read topskip twice") }
        let placement = try CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10, topFlex: unexpected())
        var moved: [PageBox] = []
        placement.appendBoxes(to: &moved, prefix: PageCut(), nativePrefixDelta: 0)
        XCTAssertEqual(moved.first?.baseline, 32)
        XCTAssertEqual(moved.first?.cumulativeFlex.filll, 3)
        XCTAssertEqual(moved.first?.cumulativeFlex.shrink, 8)
    }
}
