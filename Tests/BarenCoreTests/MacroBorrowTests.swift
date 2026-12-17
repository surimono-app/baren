import Foundation
import XCTest
@testable import BarenCore

final class MacroBorrowTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/macro-borrow")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: .computerModern).run("main.tex")
    }

    func testBorrowedBodiesMatchFrozenOriginalTraces() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where cases[name]?["exit"] as? Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testOuterScanningAndPrefixMismatchKeepTheirDiagnostics() throws {
        for (name, reason) in [
            ("outer-during-scan", "Forbidden outer control sequence while scanning"),
            ("prefix-mismatch", "Macro prefix does not match")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"),
                                    encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
            }
        }
    }

    private func emptyJob() -> EngineJob {
        EngineJob(project: .memory(["main.tex": .text("")]))
    }

    func testLongUnchangedBodySharesActualStorageAndSurvivesMutation() throws {
        let job = emptyJob()
        var macro = TeXMacro(prefix: [], delimiters: [],
                             body: Array(repeating: job.controlToken("relax"), count: 249_999),
                             optionalFirst: nil)
        job.expansion = .init(allocated: 4_999_999)
        try job.macroCall(macro)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertEqual(job.expansion.allocated, 4_999_999)
        XCTAssertEqual(frame.tokens.count, 249_999)
        try macro.body.tokens(in: job).withUnsafeBufferPointer { original in
            frame.tokens.withUnsafeBufferPointer { shared in
                XCTAssertEqual(original.baseAddress, shared.baseAddress,
                               "A lower allocation count must correspond to actual shared token storage")
            }
        }
        try macro.editBody(in: job) { $0[0] = job.controlToken("par") }
        XCTAssertEqual(frame.tokens.first?.symbol, .control("relax"))
        XCTAssertEqual(macro.body.first?.symbol, .control("par"))
    }

    func testLiteralParameterDecodingStillConsumesAllocationBudget() throws {
        let job = emptyJob()
        let marker = TeXToken(symbol: .character("#", 6), point: job.point)
        let macro = TeXMacro(prefix: [], delimiters: [],
                             body: [marker, marker, job.controlToken("relax")], optionalFirst: nil)
        job.expansion = .init(allocated: 4_999_999)
        XCTAssertThrowsError(try job.macroCall(macro)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.expansion.allocated, 5_000_001)
    }

    func testRepeatedArgumentSubstitutionStillConsumesAllocationBudget() throws {
        let job = emptyJob()
        let macro = TeXMacro(prefix: [], delimiters: [[]], body: [
            TeXToken(symbol: .character("#", 6), point: job.point),
            TeXToken(symbol: .character("1", 12), point: job.point),
            TeXToken(symbol: .character("#", 6), point: job.point),
            TeXToken(symbol: .character("1", 12), point: job.point)
        ], optionalFirst: nil)
        job.frames = [TeXFrame([job.controlToken("relax")])]
        job.expansion = .init(allocated: 5_000_000)
        XCTAssertThrowsError(try job.macroCall(macro)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.expansion.allocated, 5_000_002)
    }

    func testBorrowedBodiesRetainFrameAndExecutionLimits() throws {
        let job = emptyJob()
        let body = [job.controlToken("relax")]
        let macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        job.frames = (0..<512).map { _ in TeXFrame(body) }
        XCTAssertThrowsError(try job.macroCall(macro)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        job.frames = []
        try job.macroCall(macro)
        job.steps = EngineJob.baseStepLimit - 1
        XCTAssertThrowsError(try job.raw()) { error in
            XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
        }
    }
}
