import XCTest
@testable import BarenCore

final class PageOutputHistoryTests: XCTestCase {
    func testIndependentCursorsFallbackAndValueCopies() {
        var live = PageOutputHistory()
        live[headAt: 2] = RunningPageMaterial(header: BarenPage(widthSP: 25, heightSP: 45), headerWrites: [9])
        _ = live.columnTop(TeXGlue(widthSP: 3))
        _ = live.columnTop(TeXGlue(widthSP: 8))
        var rule = FootnoteSeparator()
        rule.height = 4
        rule.insertionRegister = 17
        _ = live.separator(rule)
        rule.height = 10

        var replay = PageOutputHistory()
        replay.prepareReplay(live.records, liveHeads: false, liveTops: false, liveSeparators: false, liveAdmissions: false)
        XCTAssertEqual(replay.columnTop(nil).widthSP, 3)
        XCTAssertNil(replay[headAt: 1])
        XCTAssertEqual(replay[headAt: 2]?.headerWrites, [9])
        var other = replay
        XCTAssertEqual(replay.columnTop(nil).widthSP, 8)
        XCTAssertEqual(replay.separator(nil).height, 4)
        XCTAssertEqual(replay.separator(nil).height, 0)
        XCTAssertEqual(replay.columnTop(nil), TeXGlue())
        XCTAssertEqual(other.separator(nil).insertionRegister, 17)
        XCTAssertEqual(other.columnTop(nil).widthSP, 8)
        XCTAssertEqual(other[headAt: 2]?.header.heightSP, 45)
        XCTAssertEqual(live.records.footnoteSeparators.count, 1)
    }

    func testResumingLiveChannelsKeepsAlreadyPackedDataAndPlaybackPosition() {
        var history = PageOutputHistory()
        history[headAt: 0] = RunningPageMaterial(header: BarenPage(widthSP: 25, heightSP: 45))
        var separator = FootnoteSeparator()
        separator.height = 12
        _ = history.separator(separator)
        var records = PageOutputRecords()
        records.columnTops = [TeXGlue(widthSP: 5), TeXGlue(widthSP: 7)]
        history.prepareReplay(records, liveHeads: true, liveTops: false, liveSeparators: true, liveAdmissions: true)
        XCTAssertEqual(history.columnTop(nil).widthSP, 5)
        history.prepareReplay(records, liveHeads: true, liveTops: false, liveSeparators: true, liveAdmissions: true)
        XCTAssertEqual(history.columnTop(nil).widthSP, 7)
        XCTAssertEqual(history[headAt: 0]?.header.widthSP, 25)
        XCTAssertEqual(history.records.footnoteSeparators.map(\.height), [12])
    }
}
