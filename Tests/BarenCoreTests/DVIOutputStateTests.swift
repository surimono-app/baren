import XCTest
@testable import BarenCore

final class DVIOutputStateTests: XCTestCase {
    func testEmptyFirstHookIsDistinctFromAnUnseenHook() {
        var state = DVIOutputState()
        XCTAssertFalse(state.firstHookChecked)
        XCTAssertFalse(state.hasFirstPageWrapper)
        state.finishFirstHook(headers: [])
        XCTAssertTrue(state.firstHookChecked)
        XCTAssertFalse(state.hasFirstPageWrapper)
        XCTAssertTrue(state.headerFiles.isEmpty)
    }

    func testFirstPageLimitLeavesPendingTokensIntactUntilConsumed() {
        var state = DVIOutputState()
        let token = TeXToken(symbol: .control("relax"), point: SourcePoint(file: "main.tex", line: 4, column: 5))
        XCTAssertTrue(state.appendFirstPageMaterial(Array(repeating: token, count: 250_000)))
        XCTAssertFalse(state.appendFirstPageMaterial([token]))
        XCTAssertTrue(state.hasFirstPageWrapper)
        XCTAssertEqual(state.takeFirstPageMaterial().count, 250_000)
        XCTAssertFalse(state.hasPendingMaterial)
        XCTAssertTrue(state.takeFirstPageMaterial().isEmpty)
        XCTAssertFalse(state.hasFirstPageWrapper)
    }

    func testPrologsFollowPhysicalPaintOrderAndOverflowDoesNotPartiallyAppend() {
        var state = DVIOutputState()
        XCTAssertTrue(state.appendPrologs(background: [1, 1], foreground: [0, 2]))
        XCTAssertTrue(state.appendPrologs(background: [3], foreground: []))
        XCTAssertEqual(state.pgfPrologs, [1, 1, 0, 2, 3])
        XCTAssertTrue(state.appendPrologs(background: [], foreground: Array(repeating: 0, count: 1018)))
        XCTAssertFalse(state.appendPrologs(background: [3], foreground: [2]))
        XCTAssertEqual(state.pgfPrologs.count, 1023)
        XCTAssertTrue(state.appendPrologs(background: [1], foreground: []))
        XCTAssertEqual(state.pgfPrologs.last, 1)
        XCTAssertEqual(state.pgfPrologs.count, 1024)
    }
}
