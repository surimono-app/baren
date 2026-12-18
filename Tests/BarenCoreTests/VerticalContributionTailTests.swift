import BarenParagraph
import XCTest
@testable import BarenCore

final class VerticalContributionTailTests: XCTestCase {
    private let point = SourcePoint(file: "main.tex", line: 1, column: 1)

    func testSourceSkipMasksNativeTailUntilRemoved() {
        var tail = VerticalContributionTail()
        tail.observed = .init(1, material: 17, penalty: 99)
        tail.setGlue(TeXGlue(widthSP: 3), retained: false)
        let kern = EngineEvent.verticalKern(-7)
        let penalty = EngineEvent.penalty(55, point)
        let skip = TeXGlue(widthSP: 11, shrink: .init(amountSP: 4))
        tail.enqueue(skip)
        XCTAssertEqual(tail.lastNodeType(native: kern), 11)
        XCTAssertEqual(tail.lastSkip(native: .addVerticalGlue(TeXGlue(widthSP: 23))), skip)
        XCTAssertEqual(tail.pendingKern(native: kern), 0)
        XCTAssertEqual(tail.pendingPenalty(native: penalty), 0)
        XCTAssertNil(tail.lastBoxMaterial(native: nil))
        XCTAssertEqual(tail.before(.removeLastPenalty(point)), .consumed)
        XCTAssertEqual(tail.before(.removeLastKern(point)), .consumed)
        XCTAssertTrue(tail.hasSourceSkips)
        XCTAssertEqual(tail.before(.removeLastGlue(point)), .consumed)
        XCTAssertEqual(tail.lastNodeType(native: kern), 12)
        XCTAssertEqual(tail.lastSkip(native: penalty), TeXGlue())
        XCTAssertEqual(tail.pendingKern(native: kern), -7)
        XCTAssertEqual(tail.pendingPenalty(native: penalty), 55)
        XCTAssertNil(tail.lastBoxMaterial(native: kern))
        XCTAssertEqual(tail.lastBoxMaterial(native: nil), 17)
        XCTAssertEqual(tail.observed.standardPenalty, 0)
        XCTAssertEqual(tail.lastSkip(native: nil).widthSP, 3)
        XCTAssertNil(tail.retainedGlue)
        XCTAssertNil(tail.pendingPenalty(native: nil))
        XCTAssertNil(tail.pendingKern(native: nil))
    }

    func testTakingQueuedSkipsPreservesInputOrderAndDetachesTheBatch() {
        var tail = VerticalContributionTail()
        let first = TeXGlue(widthSP: 7)
        let second = TeXGlue(widthSP: -2)
        tail.enqueue(first)
        XCTAssertEqual(tail.before(.text("  ", point)), .proceed)
        XCTAssertEqual(tail.before(.dimension("parindent", 9)), .proceed)
        XCTAssertEqual(tail.before(.addVerticalGlue(second)), .proceed)
        tail.enqueue(second)
        XCTAssertEqual(tail.before(.paragraph), .drainFirst)
        let detached = tail.takeSourceSkips()
        XCTAssertFalse(tail.hasSourceSkips)
        tail.enqueue(TeXGlue(widthSP: 42))
        XCTAssertEqual(detached, [first, second])
        XCTAssertEqual(tail.lastSkip(native: nil).widthSP, 42)
    }

    func testRemovalAndControlSpaceDistinguishPendingAndProcessedMaterial() {
        var tail = VerticalContributionTail()
        XCTAssertEqual(tail.before(.removeLastGlue(point)), .proceed)
        tail.enqueue(TeXGlue(widthSP: 5))
        tail.enqueue(TeXGlue(widthSP: 8))
        XCTAssertEqual(tail.before(.removeLastGlue(point)), .consumed)
        XCTAssertEqual(tail.lastSkip(native: nil).widthSP, 5)
        XCTAssertEqual(tail.before(.nullSpace(control: false, point)), .proceed)
        XCTAssertEqual(tail.before(.nullSpace(control: true, point)), .drainFirst)
        XCTAssertEqual(tail.before(.text("x", point)), .drainFirst)
        XCTAssertEqual(tail.takeSourceSkips(), [TeXGlue(widthSP: 5)])
        XCTAssertEqual(tail.before(.removeLastGlue(point)), .proceed)
    }

    func testUnknownKernAndKnownEmptyTailAreDistinct() {
        typealias Node = VerticalContributionTail.Node
        XCTAssertNil(Node(nil).standardKern)
        XCTAssertNil(Node(12).standardKern)
        XCTAssertEqual(Node(-1).standardKern, 0)
        let kern = Node(12, penalty: 42, kern: -5)
        XCTAssertEqual(kern.standardKern, -5)
        XCTAssertEqual(kern.standardPenalty, 0)
        let penalty = Node(13, penalty: 42, kern: -5)
        XCTAssertEqual(penalty.standardKern, 0)
        XCTAssertEqual(penalty.standardPenalty, 42)
    }

    func testPendingBoxKeepsItsCapturedNodeType() {
        let tail = VerticalContributionTail()
        func type(_ box: StoredHorizontalBox?) -> Int? {
            let snapshot = box.map { StoredBoxSnapshot(box: $0) }
            return tail.lastNodeType(native: .appendStoredBox(id: 1, width: 0, height: 0, depth: 0,
                                                              writes: [:], snapshot: snapshot, point))
        }
        XCTAssertNil(type(nil))
        XCTAssertEqual(type(StoredHorizontalBox(id: 1, material: -1, writes: [], width: 0, height: 0, depth: 0)), 1)
        var box = StoredHorizontalBox.emptyVerticalBox(id: 1)
        XCTAssertEqual(type(box), 2)
        box.representedVerticalNodeType = 3
        XCTAssertEqual(type(box), 3)
        XCTAssertEqual(tail.lastNodeType(native: .runningMark(left: nil, right: "R", point)), 5)
        XCTAssertEqual(tail.lastNodeType(native: .primitiveMark(TeXPageMark(number: 0, tokens: []), point)), 5)
        XCTAssertEqual(tail.lastNodeType(native: .penalty(-50, point)), 13)
        XCTAssertEqual(tail.lastNodeType(native: .addVerticalGlue(TeXGlue())), 11)
        XCTAssertEqual(tail.lastNodeType(native: .textBoundary), 9)
    }

    func testVisibleGlueAndRemovableWidthAreIndependentOfTheLastPenalty() {
        var tail = VerticalContributionTail()
        XCTAssertEqual(tail.lastNodeType(native: nil), -1)
        XCTAssertNil(tail.observed.standardPenalty)
        tail.observed = .init(13, penalty: -10_000)
        let zero = TeXGlue()
        tail.setGlue(zero, retained: false)
        XCTAssertTrue(tail.hasProcessedGlue)
        XCTAssertNil(tail.retainedGlue)
        tail.setGlue(zero, retained: true)
        XCTAssertEqual(tail.retainedGlue, zero)
        tail.clearGlue()
        XCTAssertFalse(tail.hasProcessedGlue)
        tail.startParagraph()
        XCTAssertTrue(tail.hasProcessedGlue)
        XCTAssertNil(tail.observedGlue)
        tail.clearGlue()
        XCTAssertFalse(tail.hasProcessedGlue)
        tail.startParagraph()
        tail.setGlue(TeXGlue(widthSP: 19), retained: true)
        XCTAssertEqual(tail.retainedGlue?.widthSP, 19)
        tail.clearGlue()
        XCTAssertFalse(tail.hasProcessedGlue)
        XCTAssertEqual(tail.observed.standardPenalty, -10_000)
        tail.observed = .init(nil)
        XCTAssertNil(tail.lastNodeType(native: nil))
        XCTAssertNil(tail.observed.standardPenalty)
    }
}
