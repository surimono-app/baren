import BarenParagraph
import XCTest
@testable import BarenCore

final class ColumnBodyPositionTests: XCTestCase {
    func testMovingTheTailShiftsBothCoordinatesAndKeepsThePendingKern() throws {
        var start = ColumnBodyPosition(y: 103, previousLine: (92, 4, 7))
        try start.spacing.appendGlue(TeXGlue(widthSP: 9, shrink: .init(amountSP: 3)), depth: 4)
        start.spacing.appendKern(-2, depth: 1)
        start.spacing.contribute(holdingLastKern: true)
        start.processedNativeSourceSpacing = true

        var moved = start.translated(by: -60)
        XCTAssertEqual(moved.previousLine?.baseline, 32)
        XCTAssertEqual(moved.y, 43)
        XCTAssertEqual(moved.previousLine?.depth, 4)
        XCTAssertEqual(moved.previousLine?.paragraphSkip, 7)
        XCTAssertTrue(moved.processedNativeSourceSpacing)
        XCTAssertEqual(moved.spacing.width, 7)
        XCTAssertEqual(moved.spacing.contributed.width, 13)
        XCTAssertEqual(moved.spacing.contributed.flex.shrink, 3)
        let prefix = moved.spacing.prefix(holdingLastKern: true)
        XCTAssertTrue(prefix.excludesLastKern)
        XCTAssertEqual(prefix.width, 9)
        XCTAssertEqual(prefix.absorbedDepth, 4)
        XCTAssertEqual(moved.spacing.flex.shrink, 3)

        moved.clearSpacing()
        XCTAssertFalse(moved.processedNativeSourceSpacing)
        XCTAssertEqual(moved.spacing.width, 0)
        XCTAssertFalse(moved.spacing.canBreakAtGlue)
        XCTAssertEqual(moved.spacing.contributed.width, 0)
        XCTAssertEqual(moved.spacing.contributed.flex.shrink, 0)
        XCTAssertEqual(moved.spacing.flex.shrink, 0)
        XCTAssertFalse(moved.spacing.prefix(holdingLastKern: true).excludesLastKern)
        XCTAssertEqual(moved.previousLine?.baseline, 32)
        XCTAssertEqual(moved.y, 43)
        XCTAssertEqual(start.y, 103)
        XCTAssertEqual(start.previousLine?.baseline, 92)
        XCTAssertTrue(start.processedNativeSourceSpacing)
        XCTAssertTrue(start.spacing.canBreakAtGlue)
    }

    func testPreviousDepthUsesTheOuterOverrideWithoutSavingItInTheMovedLine() {
        var position = ColumnBodyPosition()
        XCTAssertEqual(position.previousDepth(override: nil), -1000 * scaledPointsPerPoint)
        XCTAssertEqual(position.previousDepth(override: 0), 0)
        position.previousLine = (92, 4, 0)
        XCTAssertEqual(position.previousDepth(override: -1), -1)
        XCTAssertEqual(position.translated(by: 12).previousDepth(override: nil), 4)
    }

    func testMovingCursorWithoutAPreviousLineDoesNotCreateOne() {
        let moved = ColumnBodyPosition(y: -4).translated(by: 11)
        XCTAssertEqual(moved.y, 7)
        XCTAssertNil(moved.previousLine)
    }
}
