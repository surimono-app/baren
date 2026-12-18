import BarenParagraph
import XCTest
@testable import BarenCore

final class StockFootnoteCarryTests: XCTestCase {
    private let origin = StockFootnoteCarryOrigin(register: 254, boxID: 31, precedingSheet: 2,
                                                precedingBoxes: 4, precedingPenalty: 0)

    func testReadmissionRequiresTheExactPrecedingSheet() {
        let skip = TeXGlue(widthSP: 7)
        XCTAssertNil(StockFootnoteCarry(origin: nil, shippedPages: 2, skipAtReadmission: skip))
        for shipped in [1, 3] {
            XCTAssertNil(StockFootnoteCarry(origin: origin, shippedPages: shipped, skipAtReadmission: skip))
        }
    }

    func testReplayCanMatchTheOriginWithoutInventingASkipRead() throws {
        let replay = try XCTUnwrap(StockFootnoteCarry(origin: origin, shippedPages: 2, skipAtReadmission: nil))
        XCTAssertEqual(replay.origin, origin)
        XCTAssertNil(replay.packing(frozenGoal: 17))

        // A real observation may be a rigid zero or have stretch only.
        for skip in [TeXGlue(), TeXGlue(widthSP: 0, stretch: .init(amountSP: 9, order: 1))] {
            let live = try XCTUnwrap(StockFootnoteCarry(origin: origin, shippedPages: 2, skipAtReadmission: skip))
            let record = try XCTUnwrap(live.packing(frozenGoal: 17))
            XCTAssertEqual(record.origin, replay.origin)
            XCTAssertEqual(record.frozenGoal, 17)
            XCTAssertEqual(record.skipAtReadmission, skip)
        }
    }
}
