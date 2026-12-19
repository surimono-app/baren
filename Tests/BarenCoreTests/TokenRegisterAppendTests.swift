import Foundation
import XCTest
@testable import BarenCore

final class TokenRegisterAppendTests: XCTestCase {
    private func prepared(_ prefix: String = #"A{B}#1\relax"#,
                          tail: String = #"{C}#2\undefined"#,
                          extra: String = "") throws -> EngineJob {
        let setup = #"\toksdef\storage=231\toksdef\alias=231\storage{"# + prefix
            + #"}\def\append{\expandafter\storage\expandafter{\the\alias "#
            + tail.replacingOccurrences(of: "#", with: "##") + "}}"
            + extra + #"\bye"#
        let job = EngineJob(project: .memory(["setup.tex": .text(setup)]))
        _ = try job.run("setup.tex")
        guard case .macro(let macro)? = job.getMeaning(job.controlToken("append")) else {
            throw NSError(domain: "missing append test macro", code: 1)
        }
        try job.macroCall(macro)
        return job
    }

    private func drainOrdinary(_ job: EngineJob) throws {
        while let token = try job.raw() {
            if try !job.expandOne(token) { try job.execute(token) }
        }
    }

    private func tokenIdentity(_ tokens: [TeXToken]) -> [String] {
        tokens.map { token in
            String(describing: token.symbol) + "|" + String(describing: token.point)
                + "|\(token.protected)|\(token.frozenRelax)|\(token.alignmentEnd)|\(token.alignmentRead)|\(token.spelling)"
        }
    }

    func testAppendCopiesBalancedLiteralPrefixWithoutExpansion() throws {
        let fused = try prepared(), original = try prepared()
        let first = try XCTUnwrap(fused.raw())
        XCTAssertTrue(try fused.executeTokenRegisterAppend(first))
        try drainOrdinary(fused)
        try drainOrdinary(original)
        XCTAssertEqual(tokenIdentity(try XCTUnwrap(fused.state.tokenLists[231])),
                       tokenIdentity(try XCTUnwrap(original.state.tokenLists[231])))
        XCTAssertEqual(fused.point, original.point)
        XCTAssertFalse(fused.isDefined(.control("undefined")))
    }

    func testEmptyPrefixAndEmptyTailRetainTheSameRegisterValue() throws {
        for (prefix, tail) in [("", ""), ("", "tail"), ("prefix", "")] {
            let fused = try prepared(prefix, tail: tail), original = try prepared(prefix, tail: tail)
            XCTAssertTrue(try fused.executeTokenRegisterAppend(XCTUnwrap(fused.raw())))
            try drainOrdinary(fused); try drainOrdinary(original)
            XCTAssertEqual(tokenIdentity(fused.state.tokenLists[231] ?? []),
                           tokenIdentity(original.state.tokenLists[231] ?? []))
        }
    }

    func testLiveMeaningAndObservableContextsLeaveInputUntouched() throws {
        for scenario in ["the", "expandafter", "target", "source", "hook", "globaldefs", "prefix", "outer", "alignment", "packing", "frame-limit"] {
            let job = try prepared()
            let first = try XCTUnwrap(job.raw())
            switch scenario {
            case "the", "expandafter":
                job.assign(.control(scenario), .macro(TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil)), global: false)
            case "target": job.assign(.control("storage"), .countRegister(231), global: false)
            case "source": job.assign(.control("alias"), .tokenRegister(232), global: false)
            case "hook": job.afterAssignmentToken = job.controlToken("relax")
            case "globaldefs": job.state.globalDefinitions = 1
            case "prefix": job.assignmentPrefixes.insert(.global)
            case "outer": job.assign(.control("Outer"), .macro(TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)), global: false)
            case "alignment": job.tabularCellDepth = 0
            case "packing": job.isPackingStandardOutputLayer = true
            default: job.frames += Array(repeating: TeXFrame([]), count: 505)
            }
            let cursor = job.frames.last?.cursor
            let old = tokenIdentity(job.state.tokenLists[231] ?? [])
            XCTAssertFalse(try job.executeTokenRegisterAppend(first), scenario)
            XCTAssertEqual(job.frames.last?.cursor, cursor, scenario)
            XCTAssertEqual(tokenIdentity(job.state.tokenLists[231] ?? []), old, scenario)
        }
    }

    func testExpansionOnlyCallDoesNotAssignTheRegister() throws {
        let job = try prepared()
        let old = tokenIdentity(job.state.tokenLists[231] ?? [])
        XCTAssertTrue(try job.expandOne(XCTUnwrap(job.raw())))
        XCTAssertEqual(tokenIdentity(job.state.tokenLists[231] ?? []), old)
        XCTAssertEqual(try job.raw()?.symbol, .control("storage"))
    }

    func testAppendStillHonorsCumulativeAllocationAndGroupLimits() throws {
        let exhausted = try prepared("old")
        exhausted.expansion = .init(allocated: 5_000_000)
        let first = try XCTUnwrap(exhausted.raw())
        let frame = try XCTUnwrap(exhausted.frames.last)
        let registerPoint = frame.token(at: frame.cursor + 4).point
        exhausted.point = SourcePoint(file: "caller.tex", line: 2, column: 4)
        XCTAssertNotEqual(registerPoint, exhausted.point)
        XCTAssertThrowsError(try exhausted.executeTokenRegisterAppend(first)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "TeX expansion limit exceeded")
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point, registerPoint)
        }
        let fused = try prepared(String(repeating: "x", count: 249_990), tail: String(repeating: "y", count: 10))
        let original = try prepared(String(repeating: "x", count: 249_990), tail: String(repeating: "y", count: 10))
        var diagnostics: [String] = []
        for (job, optimized) in [(fused, true), (original, false)] {
            do {
                if optimized { _ = try job.executeTokenRegisterAppend(XCTUnwrap(job.raw())) }
                try drainOrdinary(job)
                XCTFail("The combined balanced group must keep its limit")
            } catch { diagnostics.append(String(describing: error)) }
        }
        XCTAssertEqual(diagnostics.count, 2)
        XCTAssertEqual(diagnostics.first, diagnostics.last)
        XCTAssertTrue(diagnostics.first?.contains("TeX group is too large") == true)
    }

    func testLongPrefixIsNotDispatchedAgain() throws {
        try checkLongPrefix(String(repeating: "x", count: 8_000), saving: 11)
        try checkLongPrefix(String(repeating: "\\relax ", count: 8_000), saving: 8_002)
    }

    private func checkLongPrefix(_ text: String, saving: Int) throws {
        let fused = try prepared(text, tail: "y")
        let original = try prepared(text, tail: "y")
        let initialFused = fused.steps, initialOriginal = original.steps
        XCTAssertTrue(try fused.executeTokenRegisterAppend(XCTUnwrap(fused.raw())))
        try drainOrdinary(fused); try drainOrdinary(original)
        XCTAssertEqual(tokenIdentity(fused.state.tokenLists[231] ?? []),
                       tokenIdentity(original.state.tokenLists[231] ?? []))
        // The ordinary group scan reads eight bounded runs for 8,000
        // ASCII letters. It must still read each control individually.
        XCTAssertEqual((original.steps - initialOriginal) - (fused.steps - initialFused), saving)
        XCTAssertEqual(fused.state.tokenLists[231]?.count, 8_001)
    }

    func testExecutionLimitIsCheckedBeforeConsumingThePattern() throws {
        let job = try prepared("old", tail: "new")
        let first = try XCTUnwrap(job.raw())
        let frame = try XCTUnwrap(job.frames.last), cursor = frame.cursor
        job.steps = EngineJob.baseStepLimit - 5
        XCTAssertThrowsError(try job.executeTokenRegisterAppend(first)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(frame.cursor, cursor)
        XCTAssertEqual(job.state.tokenLists[231]?.compactMap(\.symbol.literal).joined(), "old")
    }

    func testDeadlineIsCheckedBeforeCopyingThePrefix() throws {
        let job = try prepared("old", tail: "new")
        let first = try XCTUnwrap(job.raw())
        let frame = try XCTUnwrap(job.frames.last), cursor = frame.cursor
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try job.executeTokenRegisterAppend(first)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(frame.cursor, cursor)
        XCTAssertEqual(job.state.tokenLists[231]?.compactMap(\.symbol.literal).joined(), "old")
    }

    func testCancellationIsCheckedBeforeCopyingWithoutRawCheckpoint() async throws {
        let task = Task.detached {
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            job.state.definitions[.control("storage")] = .tokenRegister(231)
            job.state.tokenLists[231] = [job.controlToken("relax")]
            let frame = TeXFrame([job.controlToken("storage"), job.controlToken("expandafter"),
                TeXToken(symbol: .character("{", 1), point: job.point),
                job.controlToken("the"), job.controlToken("storage"),
                TeXToken(symbol: .character("}", 2), point: job.point)])
            job.frames = [frame]
            job.cancellationCheckAt = Int.max
            withUnsafeCurrentTask { $0?.cancel() }
            defer { XCTAssertEqual(frame.cursor, 0) }
            _ = try job.executeTokenRegisterAppend(job.controlToken("expandafter"))
        }
        do { _ = try await task.value; XCTFail("Cancelled token-register append completed") }
        catch is CancellationError { }
    }
}
