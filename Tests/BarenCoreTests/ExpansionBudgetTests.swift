import XCTest
@testable import BarenCore

final class ExpansionBudgetTests: XCTestCase {
    func testInstallingAFrameReportsTheCurrentInputPoint() throws {
        let job = EngineJob(project: .memory([:]))
        let token = job.controlToken("relax")
        job.point = SourcePoint(file: "caller.tex", line: 3, column: 9)
        XCTAssertNotEqual(token.point, job.point)
        try job.chargeExpansion(5_000_000)
        XCTAssertThrowsError(try job.push([token])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason, "TeX expansion limit exceeded")
            XCTAssertEqual((error as? EngineDiagnostic)?.point, job.point)
        }
        XCTAssertEqual(job.expansion.allocated, 5_000_001)
        XCTAssertTrue(job.frames.isEmpty)
    }

    func testLookaheadDoesNotSpendTheFinalTokenAndFailureIsCounted() {
        var budget = ExpansionBudget()
        XCTAssertTrue(budget.charge(4_999_999))
        XCTAssertFalse(budget.canAllocate(2))
        XCTAssertTrue(budget.canAllocate(1))
        XCTAssertEqual(budget.allocated, 4_999_999)
        XCTAssertTrue(budget.charge(1))
        XCTAssertTrue(budget.canAllocate(0))
        XCTAssertFalse(budget.canAllocate(1))
        XCTAssertFalse(budget.charge(3))
        XCTAssertEqual(budget.allocated, 5_000_003)
    }
}
