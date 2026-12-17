import Foundation
import XCTest
@testable import BarenCore

final class MacroAppendTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/macro-append")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: .computerModern).run("main.tex")
    }

    func testOrdinaryAndObservableAppendContextsMatchOriginal() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where cases[name]?["exit"] as? Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testInvalidTargetsAndRedefinedPrimitivesKeepTheirDiagnostics() throws {
        let errors = [
            "empty-target": "Expected a control sequence or active character",
            "undefined-target": "Undefined control sequence",
            "outer-argument": "Forbidden outer control sequence while scanning",
            "outer-existing-body": "Forbidden outer control sequence while scanning",
            "redefined-expandafter": "Expected opening brace of general text"
        ]
        for (name, reason) in errors {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
            }
        }
    }

    private static func preparedAppendJob() throws -> EngineJob {
        let setup = #"\long\def\append#1#2{\edef#1{\unexpanded\expandafter{#1#2}}}\def\result{A}\bye"#
        let job = EngineJob(project: .memory(["setup.tex": .text(setup)]))
        _ = try job.run("setup.tex")
        job.frames = [TeXFrame(TeXReader(file: "call.tex", text: #"\result{B}"#), restoreAt: nil)]
        return job
    }

    func testBodyMutationInvalidatesAppendMetadata() throws {
        let job = try Self.preparedAppendJob()
        XCTAssertTrue(try job.executeUnexpandedMacroAppend(job.controlToken("append")))
        guard case .macro(var result)? = job.getMeaning(job.controlToken("result")) else {
            return XCTFail("Expected appended macro")
        }
        XCTAssertEqual(result.appendUnexpandedTokenCount, 2)
        try result.editBody(in: job) { $0.append(job.controlToken("relax")) }
        XCTAssertNil(result.appendUnexpandedTokenCount)
    }

    func testExpansionOnlyDispatchKeepsTheAssignmentInTheInputStream() throws {
        let expansion = try Self.preparedAppendJob()
        XCTAssertTrue(try expansion.expandOne(expansion.controlToken("append")))
        XCTAssertEqual(try expansion.meaning(of: expansion.controlToken("result")), "macro:->A")
        XCTAssertEqual(try expansion.raw()?.symbol, .control("edef"))

        let execution = try Self.preparedAppendJob()
        XCTAssertTrue(try execution.expandOne(execution.controlToken("append"), ordinaryExecution: true))
        XCTAssertEqual(try execution.meaning(of: execution.controlToken("result")), "macro:->AB")
        XCTAssertEqual(execution.expansionDepth, 0)
    }

    func testBulkCopiesStillConsumeCumulativeAllocationBudget() throws {
        let job = try Self.preparedAppendJob()
        job.expansion = .init(allocated: 4_999_999)
        XCTAssertThrowsError(try job.executeUnexpandedMacroAppend(job.controlToken("append"))) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->A")
    }

    func testBalancedGroupLimitStillAppliesToTheCombinedBody() throws {
        let prefix = #"\long\def\append#1#2{\edef#1{\unexpanded\expandafter{#1#2}}}\def\result{"#
        let middle = #"}\append\result{"#
        let suffix = #"}\bye"#
        let old = String(repeating: "A", count: 124_999)
        let payload = String(repeating: "B", count: 125_000)
        let valid = prefix + old + middle + payload + suffix
        let job = EngineJob(project: .memory(["main.tex": .text(valid)]))
        _ = try job.run("main.tex")
        guard case .macro(let result)? = job.getMeaning(job.controlToken("result")) else {
            return XCTFail("Expected a macro below the group limit")
        }
        XCTAssertEqual(result.body.count, 249_999)
        let tooLarge = prefix + old + "A" + middle + payload + suffix
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": tooLarge])) { error in
            XCTAssertTrue(String(describing: error).contains("TeX group is too large"), String(describing: error))
        }
    }

    func testMacroInvocationLimitStillAppliesWhenTargetIsEmpty() throws {
        let prefix = #"\long\def\append#1#2{\edef#1{\unexpanded\expandafter{#1#2}}}\def\result{}\append\result{"#
        let payload = String(repeating: "A", count: 249_993)
        let valid = prefix + payload + #"}\bye"#
        let job = EngineJob(project: .memory(["main.tex": .text(valid)]))
        _ = try job.run("main.tex")
        guard case .macro(let result)? = job.getMeaning(job.controlToken("result")) else {
            return XCTFail("Expected a macro below the invocation limit")
        }
        XCTAssertEqual(result.body.count, 249_993)
        let tooLarge = prefix + payload + #"A}\bye"#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": tooLarge])) { error in
            XCTAssertTrue(String(describing: error).contains("Macro invocation is too large"), String(describing: error))
        }
    }

    func testCancellationIsCheckedBeforeBulkCopyWithoutWaitingForRawCheckpoint() async throws {
        let ready = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let job = try Self.preparedAppendJob()
            job.cancellationCheckAt = Int.max
            ready.continuation.yield(())
            ready.continuation.finish()
            resume.wait()
            return try job.executeUnexpandedMacroAppend(job.controlToken("append"))
        }
        for await _ in ready.stream { break }
        task.cancel()
        resume.signal()
        do { _ = try await task.value; XCTFail("Cancelled bulk append completed") }
        catch is CancellationError { }
    }
}
