import BarenParagraph
import XCTest
@testable import BarenCore

final class NativeSourceContributionsTests: XCTestCase {
    private let point = SourcePoint(file: "main.tex", line: 3, column: 7)
    private var box: EngineEvent {
        .appendStoredBox(id: 4, width: 6, height: 5, depth: 1, writes: [:], point)
    }

    func testDrainingHidesConsumedPrefixAndAcceptsALaterContributionOnce() throws {
        var source = NativeSourceContributions()
        XCTAssertFalse(source.beginDrain())
        XCTAssertEqual(source.spliceContext, .initial)
        try source.appendSplice([.penalty(-10_000, point), box])
        XCTAssertEqual(source.spliceContext, .afterBox)
        XCTAssertTrue(source.beginDrain())
        XCTAssertFalse(source.beginDrain())
        guard case .penalty(-10_000, _)? = try source.next() else { return XCTFail("Missing cut") }
        XCTAssertEqual(source.spliceContext, .afterBox)
        guard case .appendStoredBox? = try source.next() else { return XCTFail("Missing box") }
        XCTAssertFalse(source.hasPending)
        XCTAssertNil(source.tail)
        XCTAssertEqual(source.spliceContext, .continuation)
        try source.append(.addVerticalGlue(TeXGlue(widthSP: 17)))
        XCTAssertEqual(try source.before(.removeLastGlue(point)), .proceed)
        XCTAssertEqual(try source.next()?.verticalSkipGlue?.widthSP, 17)
        XCTAssertNil(try source.next())
        source.endDrain()
        XCTAssertFalse(source.hasSplice)
        XCTAssertFalse(source.isDraining)
        XCTAssertFalse(source.beginDrain())
    }

    func testInterruptedDrainCanResumeWithoutReplayingTheFirstNode() throws {
        var source = NativeSourceContributions()
        try source.appendSplice([box, .penalty(31, point)])
        XCTAssertTrue(source.beginDrain())
        guard case .appendStoredBox? = try source.next() else { return XCTFail("Missing box") }
        source.endDrain()
        XCTAssertTrue(source.hasPending)
        XCTAssertTrue(source.beginDrain())
        guard case .penalty(31, _)? = try source.next() else { return XCTFail("Missing penalty") }
        source.endDrain()
        XCTAssertFalse(source.hasPending)
        XCTAssertFalse(source.hasSplice)
    }

    func testInvalidSpliceDoesNotExposeAPrefixOrDisplaceEarlierMaterial() throws {
        var source = NativeSourceContributions()
        try source.append(.addVerticalGlue(TeXGlue(widthSP: 5)))
        XCTAssertNil(source.spliceContext)
        XCTAssertThrowsError(try source.appendSplice([box, .emptySpecial(point)])) {
            XCTAssertEqual(String(describing: $0), "Unsupported native source splice event")
        }
        XCTAssertEqual(source.tail?.verticalSkipGlue?.widthSP, 5)
        XCTAssertFalse(source.hasSplice)
        XCTAssertEqual(try source.before(.removeLastGlue(point)), .consumed)
        XCTAssertFalse(source.hasPending)
    }

    func testFullSourceNeverExposesHalfASpliceOrCancellation() throws {
        var source = NativeSourceContributions()
        let initial = TeXGlue(widthSP: 7)
        for _ in 0..<65_535 { try source.append(.addVerticalGlue(initial)) }
        XCTAssertThrowsError(try source.appendSplice([box, box]))
        XCTAssertFalse(source.hasSplice)
        XCTAssertEqual(source.tail?.verticalSkipGlue, initial)
        XCTAssertThrowsError(try source.coalesce(TeXGlue(widthSP: 17)))
        XCTAssertEqual(source.tail?.verticalSkipGlue, initial)
        try source.append(.verticalKern(8))
        XCTAssertThrowsError(try source.append(.verticalKern(9))) {
            XCTAssertEqual(String(describing: $0), "Native source contribution limit exceeded")
        }
        // The bound applies to unread items. Dispatching the first one
        // makes room for exactly one further item in an active drain.
        XCTAssertTrue(source.beginDrain())
        XCTAssertEqual(try source.next()?.verticalSkipGlue, initial)
        try source.append(.verticalKern(11))
        XCTAssertThrowsError(try source.append(.verticalKern(12)))
    }

    func testSourceKernsConvertOnlyWhileAContributionIsPending() throws {
        var source = NativeSourceContributions()
        let kern = EngineEvent.horizontalKern(13, point)
        XCTAssertEqual(try source.before(kern), .proceed)
        try source.appendSplice([box])
        XCTAssertEqual(try source.before(kern), .consumed)
        guard case .verticalKern(13)? = source.tail else { return XCTFail("Expected a vertical kern") }
        XCTAssertThrowsError(try source.before(.beginCenter(top: .init(), extra: .init(), atTop: false)))
        XCTAssertTrue(source.hasSplice)
        XCTAssertEqual(source.spliceContext, .continuation)
    }

    func testUnkernNeverRemovesAConsumedOrActivelyDispatchedKern() throws {
        var source = NativeSourceContributions()
        XCTAssertEqual(try source.before(.removeLastKern(point)), .proceed)
        try source.appendSplice([.verticalKern(8), .verticalKern(-4)])
        XCTAssertTrue(source.beginDrain())
        guard case .verticalKern(8)? = try source.next() else { return XCTFail("Missing first kern") }
        XCTAssertEqual(try source.before(.removeLastKern(point)), .proceed)
        guard case .verticalKern(-4)? = source.tail else { return XCTFail("Removed during dispatch") }
        source.endDrain()
        XCTAssertEqual(try source.before(.removeLastKern(point)), .consumed)
        XCTAssertEqual(try source.before(.removeLastKern(point)), .proceed)
        XCTAssertFalse(source.hasSplice)
        XCTAssertFalse(source.hasPending)
    }

    func testFloatCanFollowOnlyAnUnbrokenSeriesOfSourceSkips() throws {
        let limits = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                       topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
        let placement = FloatPlacement(type: 1, spanning: false, options: "t", boxWidth: nil, register: nil,
            topGlue: TeXGlue(), separationGlue: TeXGlue(), bottomGlue: TeXGlue(),
            floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(),
            nextColumn: limits, minimumText: 0, minimumTextRatio: 0)
        let event = EngineEvent.beginFloat(placement, point)
        var source = NativeSourceContributions()
        try source.append(.addVerticalGlue(TeXGlue(widthSP: 7)))
        try source.append(.addVerticalGlue(TeXGlue(widthSP: 4)))
        XCTAssertEqual(try source.before(event), .drainBeforeFloat)
        try source.append(.verticalKern(2))
        XCTAssertThrowsError(try source.before(event))
    }

    func testCoalescingRetainsOriginalCancellationAndReplacementAsSeparateSkips() throws {
        var source = NativeSourceContributions()
        let original = TeXGlue(widthSP: 11, stretch: .init(amountSP: 3, order: 1), shrink: .init(amountSP: 4))
        try source.appendSplice([box, .penalty(45, point), .addVerticalGlue(original)])
        try source.coalesce(TeXGlue(widthSP: 2))
        XCTAssertEqual(source.tail?.verticalSkipGlue, original)
        try source.coalesce(TeXGlue(widthSP: -4))
        XCTAssertEqual(source.tail?.verticalSkipGlue?.widthSP, 7)
        XCTAssertEqual(try source.before(.removeLastPenalty(point)), .consumed)
        XCTAssertEqual(try source.before(.removeLastGlue(point)), .consumed)
        XCTAssertEqual(source.tail?.verticalSkipGlue, TeXGlue(widthSP: -11,
            stretch: .init(amountSP: -3, order: 1), shrink: .init(amountSP: -4)))
        XCTAssertEqual(try source.before(.removeLastGlue(point)), .consumed)
        XCTAssertEqual(source.tail?.verticalSkipGlue, original)
        XCTAssertEqual(try source.before(.removeLastGlue(point)), .consumed)
        XCTAssertEqual(try source.before(.removeLastPenalty(point)), .consumed)
        XCTAssertEqual(source.spliceContext, .afterBox)
    }
}
