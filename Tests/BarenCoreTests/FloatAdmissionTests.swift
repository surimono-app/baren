import XCTest
@testable import BarenCore

final class FloatAdmissionTests: XCTestCase {
    private func candidate(_ options: String, room: Int64 = 100, topLimit: Int64 = 80,
                           bottomLimit: Int64 = 70, topQuota: Int64 = 2, totalQuota: Int64 = 4,
                           top: Int = 0, bottom: Int = 0, queued: Bool = false, inText: Bool = false,
                           atBottom: Bool = false, spanning: Bool = false, textGap: Int64 = 8,
                           hereGap: Int64 = 5) -> FloatAdmission {
        let limits = FloatColumnLimits(topCount: topQuota, bottomCount: 2, totalCount: totalQuota,
            topLimit: topLimit, bottomLimit: bottomLimit, floatPageMinimum: 40)
        let p = FloatPlacement(type: 1, spanning: spanning, options: options, boxWidth: nil, register: nil,
            topGlue: TeXGlue(), separationGlue: TeXGlue(), bottomGlue: TeXGlue(),
            floatSep: TeXGlue(widthSP: 3), textSep: TeXGlue(widthSP: textGap), inTextSep: TeXGlue(widthSP: hereGap),
            nextColumn: limits, minimumText: 20, minimumTextRatio: 0)
        return FloatAdmission(placement: p, height: 10, limits: limits, available: room,
            minimumText: 20, totalCount: top + bottom + (inText ? 1 : 0), topCount: top, bottomCount: bottom,
            topReserve: Int64(top) * 13, bottomReserve: Int64(bottom) * 13,
            queued: queued, inText: inText, atBottom: atBottom)
    }

    func testHereUsesTheLargerBodyAndRequiresRoomToSpare() {
        XCTAssertEqual(candidate("h", room: 42).incoming(natural: 21, inTextHeight: 7), .deferred)
        XCTAssertEqual(candidate("h", room: 43).incoming(natural: 21, inTextHeight: 7), .here)
        XCTAssertEqual(candidate("!h", room: 36).incoming(natural: 21, inTextHeight: 7), .deferred)
        XCTAssertEqual(candidate("!h", room: 37).incoming(natural: 21, inTextHeight: 7), .here)
        XCTAssertEqual(candidate("h", room: 35).incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertEqual(candidate("h", room: 35).waiting(), nil)
        XCTAssertEqual(candidate("!h", room: 19).waiting(), .top(gap: 8))
        XCTAssertEqual(candidate("h").waiting(), .top(gap: 8))
        XCTAssertNil(candidate("hp").waiting())
    }

    func testMarginTestsIncludeExistingTextAndHereFloatsInTheCurrentColumnOnly() {
        let full = candidate("tbp", room: 62)
        XCTAssertEqual(full.incoming(natural: 44, inTextHeight: 0), .deferred)
        XCTAssertEqual(full.waiting(), .top(gap: 8))
        XCTAssertEqual(candidate("tbp", room: 63)
            .incoming(natural: 44, inTextHeight: 0), .margin(.top(gap: 8)))
        XCTAssertEqual(candidate("b", room: 53)
            .incoming(natural: 12, inTextHeight: 15), .deferred)
        XCTAssertEqual(candidate("b", room: 54)
            .incoming(natural: 12, inTextHeight: 15), .margin(.bottom(gap: 8)))
    }

    func testOnlyExhaustedQuotasCanBeLifted() {
        XCTAssertNil(candidate("t", topQuota: 0).waiting())
        XCTAssertEqual(candidate("!t", topQuota: 0, totalQuota: 0).waiting(), .top(gap: 8))
        XCTAssertNil(candidate("!t", topQuota: -1).waiting())
        XCTAssertNil(candidate("!t", totalQuota: -1).waiting())
        XCTAssertEqual(candidate("!htbp", queued: true).incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertNil(candidate("!t", queued: true).waiting())
        XCTAssertNil(candidate("!t", spanning: true).waiting())
    }

    func testBottomQueueSkipsTheTopProbeOnlyInTheCurrentColumn() {
        // The bottom needs 20 + 10 + 3, with no new text gap. A
        // waiting box still incurs the 8-unit top probe before fallback.
        let box = candidate("tb", room: 39, bottom: 1, atBottom: true)
        XCTAssertEqual(box.incoming(natural: 0, inTextHeight: 0), .margin(.bottom(gap: 3)))
        XCTAssertNil(box.waiting())
        XCTAssertEqual(candidate("tb", room: 42, bottom: 1, atBottom: true).waiting(), .bottom(gap: 3))
        // Skipping the top probe also skips a *negative* top gap.
        XCTAssertEqual(candidate("tb", room: 31, bottom: 1, atBottom: true, textGap: -3)
            .incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertEqual(candidate("htb", room: 33, bottom: 1, atBottom: true)
            .incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertEqual(candidate("htb", room: 34, bottom: 1, atBottom: true)
            .incoming(natural: 0, inTextHeight: 0), .margin(.bottom(gap: 3)))
    }

    func testTopAttemptChargesItsGapBeforeFallingBackToBottom() {
        // 20 text + 10 box + 8 top gap + 8 bottom gap. The same kind
        // is already in the text, so the box cannot go above it.
        XCTAssertNil(candidate("tb", room: 46, inText: true).waiting())
        XCTAssertEqual(candidate("tb", room: 47, inText: true).waiting(), .bottom(gap: 8))
        XCTAssertEqual(candidate("tb", room: 39, topQuota: 0).waiting(), .bottom(gap: 8))
        XCTAssertEqual(candidate("hb", room: 34, bottom: 1, atBottom: true)
            .incoming(natural: 0, inTextHeight: 0), .margin(.bottom(gap: 3)))
    }

    func testBoxNeedsRoomBeforeEvenANegativeGap() {
        for (specifier, placement) in [("t", FloatAdmission.Margin.top(gap: -4)), ("b", .bottom(gap: -4))] {
            let exact = candidate(specifier, room: 30, textGap: -4)
            XCTAssertEqual(exact.incoming(natural: 0, inTextHeight: 0), .deferred)
            XCTAssertNil(exact.waiting())
            let extra = candidate(specifier, room: 31, textGap: -4)
            XCTAssertEqual(extra.incoming(natural: 0, inTextHeight: 0), .margin(placement))
            XCTAssertEqual(extra.waiting(), placement)
        }
        XCTAssertEqual(candidate("h", room: 30, hereGap: -4).incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertEqual(candidate("h", room: 31, hereGap: -4).incoming(natural: 0, inTextHeight: 0), .here)
    }
    func testFailedHereAttemptKeepsItsGapForTheBottomTest() {
        // With a negative margin gap the bottom can still fit after
        // a failed here test. Its required space is 20 + 5 + 10 - 3.
        XCTAssertEqual(candidate("hb", room: 32, textGap: -3)
            .incoming(natural: 0, inTextHeight: 0), .deferred)
        XCTAssertEqual(candidate("hb", room: 33, textGap: -3)
            .incoming(natural: 0, inTextHeight: 0), .margin(.bottom(gap: -3)))
        XCTAssertEqual(candidate("b", room: 32, textGap: -3)
            .incoming(natural: 0, inTextHeight: 0), .margin(.bottom(gap: -3)))
    }

    func testMarginLimitsAreStrictAndReservedSpaceCountsOnce() {
        XCTAssertNil(candidate("t", topLimit: 23, top: 1).waiting())
        XCTAssertEqual(candidate("t", topLimit: 24, top: 1).waiting(), .top(gap: 3))
        XCTAssertNil(candidate("b", bottomLimit: 23, bottom: 1).waiting())
        XCTAssertEqual(candidate("!b", bottomLimit: 0, bottom: 1).waiting(), .bottom(gap: 3))
        XCTAssertNil(candidate("!b", room: 13, bottom: 1).waiting())
        XCTAssertEqual(candidate("!b", room: 14, bottom: 1).waiting(), .bottom(gap: 3))
    }
}
