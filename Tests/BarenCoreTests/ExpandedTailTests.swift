import Foundation
import XCTest
@testable import BarenCore

final class ExpandedTailTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expanded-tail")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: .computerModern).run("main.tex")
    }

    func testExpandedTailContextsMatchFrozenOriginal() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where cases[name]?["exit"] as? Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testExpandedTailErrorsPreserveOrdinaryDiagnostics() throws {
        for (name, reason) in [
            "undefined-tail": "Undefined control sequence",
            "undefined-existing": "Undefined control sequence",
            "outer-existing": "Forbidden outer control sequence while scanning",
            "outer-existing-body": "Forbidden outer control sequence while scanning",
            "bad-parameter-tail": "Undefined parameter in macro definition"
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
            }
        }
    }

    private static func preparedTransferJob() throws -> EngineJob {
        let job = EngineJob(project: .memory(["setup.tex": .text(#"\def\stored{AB}\bye"#)]))
        _ = try job.run("setup.tex")
        let p = SourcePoint(file: "call.tex", line: 1, column: 1)
        job.frames = [TeXFrame([
            job.controlToken("expandafter"),
            TeXToken(symbol: .character("{", 1), point: p),
            job.controlToken("stored"),
            TeXToken(symbol: .character("}", 2), point: p)
        ])]
        return job
    }

    func testTransferKeepsAllocationAndExpandedBodyBudgets() throws {
        let job = try Self.preparedTransferJob()
        job.expansion = .init(allocated: 4_999_999)
        var result: [TeXToken] = []
        XCTAssertThrowsError(try job.transferUnexpandedMacroBody(to: &result)) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(try job.meaning(of: job.controlToken("stored")), "macro:->AB")

        let second = try Self.preparedTransferJob()
        result = Array(repeating: second.controlToken("relax"), count: 249_999)
        XCTAssertThrowsError(try second.transferUnexpandedMacroBody(to: &result)) { error in
            XCTAssertTrue(String(describing: error).contains("Expanded token list is too large"))
        }
    }

    func testTransferLeavesRoomForTheOrdinaryScanner() throws {
        for (count, depth, eligible) in [(509, 61, true), (510, 61, false), (509, 62, false)] {
            let job = try Self.preparedTransferJob()
            let frame = try XCTUnwrap(job.frames.last)
            let filler = TeXFrame([job.controlToken("relax")])
            job.frames = Array(repeating: filler, count: count - 1) + [frame]
            job.expansionDepth = depth
            var result: [TeXToken] = []
            XCTAssertEqual(try job.transferUnexpandedMacroBody(to: &result), eligible)
            XCTAssertEqual(frame.cursor, eligible ? 4 : 0)
            XCTAssertEqual(result.count, eligible ? 2 : 0)
            XCTAssertEqual(job.expansionDepth, depth)
        }
    }

    func testIneligiblePatternDoesNotConsumeInput() throws {
        let job = try Self.preparedTransferJob()
        job.frames[0].tokens[0] = job.controlToken("relax")
        let allocated = job.expansion.allocated
        var result: [TeXToken] = []
        XCTAssertFalse(try job.transferUnexpandedMacroBody(to: &result))
        XCTAssertEqual(job.frames[0].cursor, 0)
        XCTAssertEqual(job.expansion.allocated, allocated)
        XCTAssertTrue(result.isEmpty)
    }

    func testCancellationIsCheckedBeforeTransfer() async throws {
        let ready = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let job = try Self.preparedTransferJob()
            job.cancellationCheckAt = Int.max
            ready.continuation.yield(())
            ready.continuation.finish()
            resume.wait()
            var result: [TeXToken] = []
            return try job.transferUnexpandedMacroBody(to: &result)
        }
        for await _ in ready.stream { break }
        task.cancel()
        resume.signal()
        do { _ = try await task.value; XCTFail("Cancelled transfer completed") }
        catch is CancellationError { }
    }
}
