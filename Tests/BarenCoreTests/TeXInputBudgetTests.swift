import XCTest
@testable import BarenCore

final class TeXInputBudgetTests: XCTestCase {
    func testInputDiagnosticsUseTheReadKindAndOrigin() throws {
        let origin = SourcePoint(file: "figure.tex", line: 3, column: 6)
        let cases: [(TeXInputBudget.Use, SourcePoint?, String)] = [
            (.eps, origin, "EPS input limit exceeded"),
            (.data, origin, "Job input limit exceeded"),
            (.rescan, nil, "Job input limit exceeded in token-list rescan"),
            (.recovery, nil, "Job input limit exceeded")
        ]
        for (use, point, reason) in cases {
            let job = EngineJob(project: .memory([:]))
            try job.chargeInput(ProjectInputs.jobLimit, for: .data)
            XCTAssertThrowsError(try job.chargeInput(1, for: use, at: point)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, reason)
                XCTAssertEqual((error as? EngineDiagnostic)?.point, point ?? job.point)
            }
        }
    }

    func testPNGReadsDoNotEarnStepsOrExemptSourceReads() {
        var budget = TeXInputBudget()
        for use in [TeXInputBudget.Use.pngImage, .pngMetadata] {
            XCTAssertTrue(budget.charge(ProjectInputs.rasterLimit - 1, for: use))
            XCTAssertTrue(budget.charge(1, for: use))
            XCTAssertFalse(budget.charge(1, for: use))
        }
        XCTAssertEqual(budget.bytesRead, 0)
        XCTAssertEqual(budget.pngImageBytes, ProjectInputs.rasterLimit)
        XCTAssertEqual(budget.pngMetadataBytes, ProjectInputs.rasterLimit)
        XCTAssertEqual(budget.stepLimit, TeXInputBudget.baseStepLimit)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
        XCTAssertTrue(budget.charge(ProjectInputs.jobLimit, for: .data))
        XCTAssertFalse(budget.charge(1, for: .source("figure.png")))
        XCTAssertEqual(budget.stepLimit, TeXInputBudget.baseStepLimit)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
    }

    func testOnlyTheFirstTeXReadOfEachPathAddsStepCredit() {
        var budget = TeXInputBudget()
        XCTAssertTrue(budget.charge(262_144, for: .data))
        XCTAssertTrue(budget.charge(262_144, for: .rescan))
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
        XCTAssertTrue(budget.charge(262_144, for: .source("main.tex")))
        XCTAssertEqual(budget.stepLimit, 4_000_000)
        XCTAssertTrue(budget.charge(262_144, for: .source("main.tex")))
        XCTAssertEqual(budget.bytesRead, 4 * 262_144)
        XCTAssertEqual(budget.stepLimit, 4_000_000)
        XCTAssertTrue(budget.charge(1, for: .source("chunk.tex")))
        XCTAssertEqual(budget.stepLimit, 4_000_004)
        XCTAssertTrue(budget.charge(1_048_576, for: .source("big.sty")))
        XCTAssertEqual(budget.stepLimit, 8_000_000)
        XCTAssertEqual(budget.loadedTeXSources, ["main.tex", "chunk.tex", "big.sty"])
    }

    func testReopeningAFileSpendsInputBytesButDoesNotRenewStepCredit() throws {
        let comment = "%" + String(repeating: "x", count: 1_022) + "\n"
        let contents = String(repeating: comment, count: 256) + "%"
        let job = EngineJob(project: .memory(["main.tex": .text(contents)]))
        try job.readFile("main.tex")
        XCTAssertThrowsError(try job.readFile("main.tex")) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "Recursive input: main.tex")
        }
        XCTAssertEqual(job.inputBudget.bytesRead, 262_145)
        XCTAssertNil(try job.raw())
        XCTAssertTrue(job.frames.isEmpty)
        try job.readFile("main.tex")
        XCTAssertEqual(job.inputBudget.bytesRead, 524_290)
        XCTAssertEqual(job.inputBudget.stepLimit, 4_000_004)
        XCTAssertEqual(job.inputs, ["main.tex"])
        try job.spend(4_000_003 - job.steps)
        XCTAssertThrowsError(try job.spend()) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "TeX execution limit exceeded")
        }
    }

    func testRejectedSourceCannotActivateADriverOrIncreaseTheCeiling() {
        var budget = TeXInputBudget()
        for _ in 0..<8 { XCTAssertTrue(budget.charge(1_048_576, for: .data)) }
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit)
        XCTAssertFalse(budget.charge(262_145, for: .source("pdftex.def")))
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit + 262_145)
        XCTAssertTrue(budget.loadedTeXSources.isEmpty)
        XCTAssertEqual(budget.stepLimit, 4_000_000)
    }

    func testRejectedEPSAndRecoveryLeaveSpaceForAnExactFit() {
        var budget = TeXInputBudget()
        XCTAssertFalse(budget.charge(65_537, for: .eps))
        XCTAssertEqual(budget.bytesRead, 0)
        XCTAssertTrue(budget.charge(65_536, for: .eps))
        XCTAssertTrue(budget.charge(ProjectInputs.jobLimit - 65_539, for: .data))
        XCTAssertFalse(budget.charge(4, for: .eps))
        XCTAssertFalse(budget.charge(4, for: .recovery))
        XCTAssertTrue(budget.charge("文".utf8.count, for: .recovery))
        XCTAssertEqual(budget.bytesRead, ProjectInputs.jobLimit)
    }
}
