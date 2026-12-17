import XCTest
@testable import BarenCore

// Scanner fixtures place jobs next to a poll or step limit instead of
// executing millions of tokens. Only tests can set the counters separately.
extension EngineJob {
    var steps: Int {
        get { execution.count }
        set { execution = ExecutionSteps(count: newValue, nextPoll: execution.nextPoll) }
    }

    var cancellationCheckAt: Int {
        get { execution.nextPoll }
        set { execution = ExecutionSteps(count: execution.count, nextPoll: newValue) }
    }
}

final class ExecutionStepsTests: XCTestCase {
    func testExclusiveLimitIsCheckedBeforePolling() throws {
        var work = ExecutionSteps(count: 98, nextPoll: 100)
        XCTAssertEqual(work.available(before: 100), 1)
        XCTAssertEqual(work.beforeNextCheck(limit: 200), 1)
        XCTAssertTrue(try work.charge(1, limit: 100))
        XCTAssertEqual(work.beforeNextCheck(limit: 100), 0)
        XCTAssertFalse(try work.charge(1, limit: 100))
        XCTAssertEqual(work.nextPoll, 100)
        XCTAssertEqual(work.count, 100)
    }

    func testFusedReadCrossingAPollHasTheSameCostAndDistanceAsOrdinaryReads() throws {
        var paired = ExecutionSteps(count: 10, nextPoll: 11)
        XCTAssertTrue(try paired.charge(1, limit: 100))
        XCTAssertTrue(try paired.charge(1, limit: 100))
        paired.combineOperandReads()
        var fused = ExecutionSteps(count: 10, nextPoll: 11)
        XCTAssertTrue(try fused.charge(1, limit: 100))
        fused.preservePollDistance(afterReading: 2)
        XCTAssertEqual(paired.count, 11)
        XCTAssertEqual(paired.untilPoll, ExecutionSteps.pollInterval - 1)
        XCTAssertEqual(paired.count, fused.count)
        XCTAssertEqual(paired.nextPoll, fused.nextPoll)
    }

    func testEveryPollPositionInABoundedBatchMatchesIndividualReads() throws {
        for length in [2, 3, ExecutionSteps.pollInterval] {
            for offset in 1...(length + 1) {
                var ordinary = ExecutionSteps(count: 17, nextPoll: 17 + offset)
                var batch = ordinary
                for _ in 0..<length {
                    guard try ordinary.charge(1, limit: 2_000) else { return XCTFail("Unexpected limit") }
                }
                XCTAssertTrue(try batch.charge(1, limit: 2_000))
                batch.preservePollDistance(afterReading: length)
                XCTAssertEqual(batch.count, 18)
                XCTAssertEqual(batch.untilPoll, ordinary.untilPoll, "length \(length), poll \(offset)")
            }
        }
    }

    func testInspectionPreservesInputDistanceAndUnboundedPoll() throws {
        for next in [4, 5, Int.max] {
            var work = ExecutionSteps(count: 3, nextPoll: next)
            XCTAssertTrue(try work.chargeInspection(limit: 5))
            XCTAssertEqual(work.count, 4)
            XCTAssertEqual(work.nextPoll, next == Int.max ? Int.max : next + 1)
            XCTAssertFalse(try work.chargeInspection(limit: 5))
            XCTAssertEqual(work.count, 5)
            XCTAssertEqual(work.nextPoll, next == Int.max ? Int.max : next + 1)
        }
    }
}
