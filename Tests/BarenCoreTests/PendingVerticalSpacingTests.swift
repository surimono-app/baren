import BarenParagraph
import XCTest
@testable import BarenCore

final class PendingVerticalSpacingTests: XCTestCase {
    func testRepackingDistinguishesAnEmptyTailFromAZeroDepthAlreadyInGlue() throws {
        var empty = PendingVerticalSpacing()
        empty.resumeAfterFloat(heldDepth: 7)
        XCTAssertEqual(empty.contributed.width, 0)
        empty.appendKern(2, depth: 0)
        empty.resumeAfterFloat(heldDepth: 5)
        XCTAssertFalse(empty.prefix(holdingLastKern: true).excludesLastKern)
        XCTAssertEqual(empty.prefix(holdingLastKern: true).outputDepth, 5)
        XCTAssertEqual(empty.contributed.width, 7)

        var withGlue = PendingVerticalSpacing()
        try withGlue.appendGlue(TeXGlue(), depth: 0)
        withGlue.resumeAfterFloat(heldDepth: 7)
        XCTAssertEqual(withGlue.contributed.width, 7)
        withGlue.appendKern(2, depth: 7)
        withGlue.resumeAfterFloat(heldDepth: 5)
        XCTAssertFalse(withGlue.prefix(holdingLastKern: true).excludesLastKern)
        XCTAssertEqual(withGlue.prefix(holdingLastKern: true).outputDepth, 5)
        XCTAssertEqual(withGlue.contributed.width, 7)
        withGlue.resumeAfterFloat(heldDepth: 2)
        XCTAssertEqual(withGlue.contributed.width, 4)
    }

    func testGlueCutAndRegisterReadHoldOnlyTheLastKern() throws {
        var spacing = PendingVerticalSpacing()
        let skip = TeXGlue(widthSP: 19, shrink: .init(amountSP: 2))
        try spacing.appendGlue(skip, depth: 0)
        spacing.appendKern(5, depth: 4)
        spacing.appendKern(-3, depth: 4)
        XCTAssertTrue(spacing.canBreakAtGlue)
        XCTAssertEqual(spacing.width, 21)
        XCTAssertEqual(spacing.contributed.width, 0)
        XCTAssertEqual(spacing.contributed.flex.shrink, 0)

        let cut = spacing.prefix(holdingLastKern: true)
        XCTAssertTrue(cut.excludesLastKern)
        XCTAssertEqual(cut.width, 24)
        XCTAssertEqual(cut.outputDepth, 4)
        spacing.contribute(holdingLastKern: true)
        XCTAssertEqual(spacing.contributed.width, 28)
        XCTAssertEqual(spacing.contributed.flex.shrink, 2)
        spacing.endKernLookahead()
        XCTAssertFalse(spacing.prefix(holdingLastKern: true).excludesLastKern)
        spacing.contribute()
        XCTAssertEqual(spacing.contributed.width, 25)
    }

    func testOnlyAColumnSnapshotCanRestoreTheLookaheadAfterABoxConsumesItsWidth() {
        var spacing = PendingVerticalSpacing()
        spacing.appendKern(5, depth: 3)
        let saved = spacing
        spacing.consumeGeometry()
        spacing.canBreakAtGlue = false
        let empty = spacing.prefix(holdingLastKern: true)
        XCTAssertFalse(empty.excludesLastKern)
        XCTAssertEqual(empty.width, 0)
        spacing = saved
        XCTAssertTrue(spacing.canBreakAtGlue)
        let before = spacing.prefix(holdingLastKern: true)
        XCTAssertTrue(before.excludesLastKern)
        XCTAssertEqual(before.outputDepth, 0)
        XCTAssertEqual(before.width, 0)
        spacing.contribute()
        XCTAssertEqual(spacing.contributed.width, 8)
    }

    func testColumnSnapshotKeepsTheContributedPrefixAndUnexaminedTailSeparate() throws {
        var spacing = PendingVerticalSpacing()
        let first = TeXGlue(widthSP: 21, stretch: .init(amountSP: 13, order: 2), shrink: .init(amountSP: 3))
        try spacing.appendGlue(first, depth: 8)
        spacing.contribute()
        let second = TeXGlue(widthSP: 15, stretch: .init(amountSP: 9), shrink: .init(amountSP: 1))
        try spacing.appendGlue(second, depth: 8)
        let saved = spacing
        spacing.consumeGeometry()
        XCTAssertEqual(spacing.width, 0)
        XCTAssertEqual(spacing.outputDepth, 0)
        XCTAssertEqual(spacing.flex.fill, 0)
        XCTAssertEqual(spacing.contributed.width, 0)

        spacing = saved
        XCTAssertEqual(spacing.width, 36)
        XCTAssertEqual(spacing.outputDepth, 8)
        XCTAssertEqual(spacing.contributed.width, 29)
        XCTAssertEqual(spacing.contributed.flex.shrink, 3)
        XCTAssertEqual(spacing.flex.shrink, 4)
        try spacing.removeGlue(second)
        XCTAssertEqual(spacing.flex.stretch, 0)
        XCTAssertEqual(spacing.flex.fill, 13)
        XCTAssertEqual(spacing.width, 21)
        XCTAssertEqual(spacing.outputDepth, 8)
    }

    func testFloatReturnUsesFrozenWidthAndCancelsOnlyKnownElasticity() throws {
        var spacing = PendingVerticalSpacing()
        let separation = TeXGlue(widthSP: 120, stretch: .init(amountSP: 20), shrink: .init(amountSP: 9))
        let skip = TeXGlue(widthSP: 88, stretch: .init(amountSP: 5), shrink: .init(amountSP: 6))
        try spacing.setFloatSeparation(separation, depth: 4, cancellingWidth: 10, cancellingGlue: skip)
        spacing.contribute()
        XCTAssertEqual(spacing.contributed.width, 114)
        XCTAssertEqual(spacing.flex.stretch, 15)
        XCTAssertEqual(spacing.contributed.flex.shrink, 3)
        try spacing.setFloatSeparation(separation, depth: 3, cancellingWidth: 10, cancellingGlue: nil)
        spacing.contribute()
        XCTAssertEqual(spacing.contributed.width, 113)
        XCTAssertEqual(spacing.flex.stretch, 20)
        XCTAssertEqual(spacing.contributed.flex.shrink, 9)
        let invalid = TeXGlue(widthSP: 10, shrink: .init(amountSP: 1, order: 1))
        XCTAssertThrowsError(try spacing.appendGlue(invalid, depth: 2))
        XCTAssertThrowsError(try spacing.setFloatSeparation(separation, depth: 3, cancellingWidth: 1, cancellingGlue: invalid))
    }
}
