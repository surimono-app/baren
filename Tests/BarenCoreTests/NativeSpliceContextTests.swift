import BarenParagraph
import XCTest
@testable import BarenCore

final class NativeSpliceContextTests: XCTestCase {
    private let point = SourcePoint(file: "probe.tex", line: 7, column: 4)
    private let cut = PackedVerticalNode.penalty(-10_000)
    private let skip = PackedVerticalNode.glue(TeXGlue(widthSP: 5))
    private let plain = StoredHorizontalBox(id: 4, material: 4, writes: [], width: 3, height: 2, depth: 1)
    private var box: PackedVerticalNode { .box(plain) }

    func testFirstListNeedsABoxBeyondAForcedBreak() {
        let start = NativeSpliceContext.initial
        XCTAssertFalse(start.accepts([], writes: [:]))
        XCTAssertFalse(start.accepts([box, cut], writes: [:]))
        XCTAssertFalse(start.accepts([box, .penalty(-9_999), box], writes: [:]))
        XCTAssertTrue(start.accepts([cut, box], writes: [:]))
        XCTAssertTrue(start.accepts([box, .penalty(-10_001), box, cut], writes: [:]))
        XCTAssertTrue(NativeSpliceContext.continuation.accepts([box], writes: [:]))
        XCTAssertTrue(NativeSpliceContext.afterBox.accepts([], writes: [:]))
    }

    func testInterlineMaterialRequiresTheNextBoxWithoutCrossingAMarkOrDepthAssignment() {
        let more = NativeSpliceContext.continuation
        let mark = PackedVerticalNode.mark(TeXPageMark(number: 0, tokens: []), point)
        XCTAssertTrue(more.accepts([box, .kern(3), skip, cut, skip, box], writes: [:]))
        XCTAssertTrue(more.accepts([box, .kern(0), box], writes: [:]))
        for invalid in [[skip, box], [box, skip], [box, .kern(1)], [box, .kern(1), cut, box],
                        [box, skip, .kern(1), box], [box, skip, mark, box],
                        [box, .previousDepth(3), skip, box], [box, skip, .previousDepth(0), box]] {
            XCTAssertFalse(more.accepts(invalid, writes: [:]))
        }
    }

    func testOnlyThePreviousListCanAuthorizeLeadersInfiniteGlueRulesAndTrailingKerns() {
        let leader = VerticalLeader(.rule(width: 17), at: point)
        let nodes: [PackedVerticalNode] = [
            .glue(TeXGlue(), leader: leader), .glue(TeXGlue(stretch: .init(amountSP: 1, order: 1))),
            .glue(TeXGlue(shrink: .init(amountSP: 1, order: 1))),
            .rule(width: nil, height: 1, depth: 0, point: point)
        ]
        for node in nodes {
            let list = [cut, box, node, box]
            XCTAssertFalse(NativeSpliceContext.initial.accepts(list, writes: [:]))
            XCTAssertFalse(NativeSpliceContext.continuation.accepts(list, writes: [:]))
            XCTAssertTrue(NativeSpliceContext.afterBox.accepts(list, writes: [:]))
        }
        XCTAssertTrue(NativeSpliceContext.afterBox.accepts([.kern(7)], writes: [:]))
    }

    func testStreamNodesAndBoxWritesHaveDifferentOwnership() {
        let operations: [TeXFileState.Operation] = [
            .write(4, []), .open(4, "out"), .close(4), .savePosition,
            .label(4, "l", .init(value: [], title: [], target: [], extra: [], occurrence: .original)),
            .contents(.init(stream: 4, ext: "toc", level: nil, tokens: []))
        ]
        let writes = Dictionary(uniqueKeysWithValues: operations.enumerated().map {
            ($0.offset, TeXFileState.Deferred(operation: $0.element, point: point))
        })
        let after = NativeSpliceContext.afterBox
        let first = NativeSpliceContext.initial
        let more = NativeSpliceContext.continuation
        for id in 0...operations.count { // Include one missing entry.
            let stream = PackedVerticalNode.deferredIO(id, savesPosition: false, point)
            XCTAssertFalse(first.accepts([cut, box, stream], writes: writes))
            XCTAssertFalse(more.accepts([stream], writes: writes))
            XCTAssertEqual(after.accepts([stream], writes: writes), id < 3)
            XCTAssertFalse(after.accepts([.deferredIO(id, savesPosition: true, point)], writes: writes))
            var saved = StoredHorizontalBox(id: 2, material: 2, writes: [id], rawWrites: [id],
                                            width: 0, height: 0, depth: 0)
            XCTAssertEqual(first.accepts([cut, .box(saved)], writes: writes), id == 0)
            XCTAssertEqual(more.accepts([.box(saved)], writes: writes), id == 0)
            XCTAssertEqual(after.accepts([.box(saved)], writes: writes), id < 3)
            saved.rawWrites.append(9)
            XCTAssertFalse(after.accepts([.box(saved)], writes: writes))
        }
    }

    func testAValidPrefixCannotHideAnUnsupportedPlacementOrDestination() {
        var placed = plain
        placed.placement = .paragraph(indent: 9)
        let after = NativeSpliceContext.afterBox
        XCTAssertTrue(after.accepts([.box(placed)], writes: [:]))
        placed.horizontalShift = 2
        XCTAssertFalse(after.accepts([box, cut, .box(placed)], writes: [:]))
        placed.horizontalShift = 0
        placed.packedHeight = 8
        XCTAssertFalse(after.accepts([box, cut, .box(placed)], writes: [:]))
        XCTAssertFalse(after.accepts([box, cut, .destination("a", point)], writes: [:]))
    }
}
