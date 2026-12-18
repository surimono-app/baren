import XCTest
@testable import BarenCore

final class ColumnRemainderTests: XCTestCase {
    private func rule(_ id: Int) -> PageRule {
        PageRule(xSP: 10, ySP: 11, widthSP: 0, heightSP: 0, deferredIO: id)
    }

    func testSeparatesPagePaintMarksAndWritesAtTheirOriginalOffsets() throws {
        var page = BarenPage(widthSP: 50, heightSP: 100)
        page.rules = [rule(10), rule(12), rule(13)]
        page.anchors = [PageAnchor(id: "before", xSP: 1, ySP: 2), PageAnchor(id: "after", xSP: 3, ySP: 4)]
        page.paintOrder = [PaintStep(kind: "rule", index: 0), PaintStep(kind: "colorPush", index: 7),
                           PaintStep(kind: "rule", index: 2), PaintStep(kind: "rule", index: 1)]
        var writes: [Int]? = [10, 13, 12]
        var marks: [ColumnMark]? = [.tex(TeXPageMark(number: 4, tokens: [])), .tex(TeXPageMark(number: 5, tokens: []))]
        let cut = PageCut(rules: 1, painted: 1, anchors: 1, writes: 1, marks: 1, nativeNodes: 1)
        XCTAssertThrowsError(try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes, after: cut,
            boxes: [], history: PageBreakHistory(), nativeLines: [], nativeNodes: [.emptyWrite, .kern(2)],
            rebuiltDestinations: ["before"]))
        XCTAssertEqual(writes, [10, 13, 12])
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [10, 12, 13])
        XCTAssertEqual(page.paintOrder?.map(\.index), [0, 7, 2, 1])
        XCTAssertEqual(marks?.count, 2)
        XCTAssertEqual(page.anchors.map(\.id), ["before", "after"])
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes, after: cut,
            boxes: [], history: PageBreakHistory(), nativeLines: [], nativeNodes: [.emptyWrite, .kern(2)],
            rebuiltDestinations: ["after"])
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [10])
        XCTAssertEqual(page.anchors.map(\.id), ["before"])
        XCTAssertEqual(page.paintOrder, [PaintStep(kind: "rule", index: 0)])
        XCTAssertEqual(writes, [10])
        XCTAssertEqual(marks?.count, 1)
        XCTAssertTrue(suffix.hasMaterial)
        XCTAssertEqual(suffix.writes, [13, 12])
        XCTAssertEqual(suffix.rules.compactMap(\.deferredIO), [12, 13])
        XCTAssertEqual(suffix.order?.map(\.index), [7, 2, 1])
        XCTAssertEqual(suffix.anchors.map(\.id), ["after"])
        XCTAssertEqual(suffix.nativeNodes.count, 1)
        let prefix = try XCTUnwrap(suffix.leadingMaterial())
        XCTAssertEqual(prefix.marks.compactMap(\.deferredOperationID), [13, 12])
        guard case .pageMark(.tex(let mark))? = prefix.marks.last else { return XCTFail("Missing carried mark") }
        XCTAssertEqual(mark.number, 5)
    }

    func testOnlyLaterBoxBreaksCanBeReplayed() throws {
        var page = BarenPage(widthSP: 50, heightSP: 100)
        var writes: [Int]?
        var marks: [ColumnMark]?
        var history = PageBreakHistory()
        let boxes = (0..<3).map { i in
            PageBox(start: PageCut(boxes: i), baseline: Int64(i + 1) * 10, height: 9, depth: 1,
                    cumulativeFlex: PageFlex(), widthContribution: 6)
        }
        for i in 1...3 { _ = history.record(PageBreakPoint(cut: PageCut(boxes: i), penalty: -5), cost: 0) }
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(boxes: 1), boxes: boxes, history: history, nativeLines: [], nativeNodes: [])
        XCTAssertTrue(suffix.hasMaterial)
        XCTAssertEqual(suffix.boxes.map(\.baseline), [20, 30])
        XCTAssertEqual(suffix.points.map(\.cut.boxes), [2, 3])
        XCTAssertNil(try suffix.leadingMaterial())
        XCTAssertNil(suffix.order)
        XCTAssertNil(marks)
        XCTAssertNil(writes)
    }

    func testInvalidCutCannotPartiallyDetachThePage() throws {
        var page = BarenPage(widthSP: 50, heightSP: 100)
        page.rules = [rule(1)]
        page.trackPaintOrder(forAnchorsOnly: true)
        var writes: [Int]? = [1]
        var marks: [ColumnMark]?
        for cut in [PageCut(boxes: -1), PageCut(anchors: 1), PageCut(writes: 2), PageCut(painted: 2),
                    PageCut(nativeNodes: 2), PageCut(nativeLines: 1), PageCut(marks: 1)] {
            XCTAssertThrowsError(try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
                after: cut, boxes: [], history: PageBreakHistory(), nativeLines: [], nativeNodes: []))
            XCTAssertEqual(page.rules.compactMap(\.deferredIO), [1])
            XCTAssertEqual(page.paintOrder, [PaintStep(kind: "rule", index: 0)])
            XCTAssertEqual(writes, [1])
        }
        let empty = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(rules: 1, painted: 1, writes: 1), boxes: [], history: PageBreakHistory(),
            nativeLines: [], nativeNodes: [.penalty(1)])
        XCTAssertFalse(empty.hasMaterial)
        XCTAssertTrue(empty.anchorOnlyOrder)
        XCTAssertEqual(empty.order, [])
    }
}
