import XCTest
@testable import BarenCore

final class EmptyColumnBoxTests: XCTestCase {
    func testOnlyTheReturnedBoxCarriesANoBreakPenalty() throws {
        let skip = TeXGlue(widthSP: 2, stretch: .init(amountSP: 4, order: 2), shrink: .init(amountSP: 3))
        let prefix = try XCTUnwrap(ClearPagePrefix(retaining: skip))
        let returned = EmptyColumnBox(returning: prefix, from: 12)
        let crowded = try EmptyColumnBox(firstBaseline: 14, topSkip: skip)
        for (empty, expected) in [(returned, 4), (crowded, 3)] {
            var nodes: [NativeColumnNode] = [.emptyWrite]
            let box = empty.record(startingAt: PageCut(nativeNodes: nodes.count), native: true, nodes: &nodes)
            XCTAssertEqual(box.start.nativeNodes, 1)
            XCTAssertEqual(box.baseline, 14)
            XCTAssertEqual(box.height, 0)
            XCTAssertEqual(box.depth, 0)
            XCTAssertEqual(box.widthContribution, 0)
            XCTAssertEqual(box.cumulativeFlex, PageFlex(fill: 4, shrink: 3))
            XCTAssertEqual(nodes.count, expected)
            guard nodes.count == expected, case .emptyWrite = nodes[0],
                  case .glue(let recorded, nil) = nodes[1], case .emptyVBox = nodes[2] else {
                return XCTFail("Expected the original write, topskip and empty vbox")
            }
            XCTAssertEqual(recorded, skip)
            if expected == 4 {
                guard case .penalty(let value) = nodes[3] else { return XCTFail("Missing penalty") }
                XCTAssertEqual(value, PageBreakCost.forbidden)
            }
        }
    }

    func testNegativeTopSkipKeepsItsStretchButContributesNoWidth() throws {
        let skip = TeXGlue(widthSP: -5, stretch: .init(amountSP: 9))
        let empty = try EmptyColumnBox(firstBaseline: 40, topSkip: skip)
        var nodes: [NativeColumnNode] = []
        let silent = empty.record(startingAt: PageCut(), native: false, nodes: &nodes)
        XCTAssertTrue(nodes.isEmpty)
        XCTAssertEqual(silent.baseline, 40)
        XCTAssertEqual(silent.cumulativeFlex, PageFlex(stretch: 9))
        let recorded = empty.record(startingAt: PageCut(), native: true, nodes: &nodes)
        XCTAssertEqual(recorded.cumulativeFlex, silent.cumulativeFlex)
        guard case .glue(let top, nil)? = nodes.first else { return XCTFail("Missing topskip") }
        XCTAssertEqual(top, TeXGlue(stretch: skip.stretch))
    }

    func testPendingSpacingIsCountedOnceAndOnlyTheNewGapIsRecorded() throws {
        let last = PageBox(start: PageCut(), baseline: 30, height: 6, depth: 3,
                           cumulativeFlex: PageFlex(stretch: 2), widthContribution: 8)
        let pending = TeXGlue(widthSP: 7, stretch: .init(amountSP: 4))
        var spacing = PendingVerticalSpacing()
        try spacing.appendGlue(pending, depth: 3)
        spacing.appendKern(-2, depth: 3)
        let gap = TeXGlue(widthSP: 11, stretch: .init(amountSP: 1, order: 1))
        for extra in [nil, gap] {
            let empty = try EmptyColumnBox(after: last, spacing: spacing, extraGap: extra)
            var nodes: [NativeColumnNode] = [.glue(pending), .kern(-2)]
            let cut = PageCut(boxes: 1, nativeNodes: nodes.count)
            let box = empty.record(startingAt: cut, native: true, nodes: &nodes)
            XCTAssertEqual(box.start.nativeNodes, 2)
            XCTAssertEqual(box.baseline, extra == nil ? 38 : 49)
            XCTAssertEqual(box.cumulativeFlex, PageFlex(stretch: 6, fil: extra == nil ? 0 : 1))
            XCTAssertEqual(nodes.count, extra == nil ? 3 : 4)
            guard case .emptyVBox? = nodes.last else { return XCTFail("Missing empty vbox") }
            if let extra {
                guard case .glue(let actual, nil)? = nodes.dropFirst(box.start.nativeNodes).first else { return XCTFail("Missing extra gap") }
                XCTAssertEqual(actual, extra)
            }
        }
        let invalid = TeXGlue(shrink: .init(amountSP: 1, order: 1))
        XCTAssertThrowsError(try EmptyColumnBox(firstBaseline: 10, topSkip: invalid))
        XCTAssertThrowsError(try EmptyColumnBox(after: last, spacing: spacing, extraGap: invalid))
    }
}
