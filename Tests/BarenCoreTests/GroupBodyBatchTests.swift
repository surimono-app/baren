import Foundation
import XCTest
@testable import BarenCore

final class GroupBodyBatchTests: XCTestCase {
    private func token(_ scalar: Unicode.Scalar, category: Int = 11, column: Int = 1) -> TeXToken {
        TeXToken(symbol: .character(scalar, category), point: SourcePoint(file: "argument.tex", line: 8, column: column))
    }

    private func job(_ tokens: [TeXToken], ordinaryReads: Bool) -> EngineJob {
        let result = EngineJob(project: .memory(["main.tex": .text("")]))
        // An unused outer definition disables batching without changing any
        // token in this input. The ordinary scanner is the comparison baseline.
        if ordinaryReads {
            result.assign(.control("UnusedOuter"), .macro(TeXMacro(
                prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)), global: false)
        }
        result.frames = [TeXFrame(tokens)]
        result.point = SourcePoint(file: "call.tex", line: 2, column: 3)
        return result
    }

    private func sameToken(_ actual: TeXToken, _ expected: TeXToken, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.symbol, expected.symbol, file: file, line: line)
        XCTAssertEqual(actual.point, expected.point, file: file, line: line)
        XCTAssertEqual(actual.protected, expected.protected, file: file, line: line)
        XCTAssertEqual(actual.frozenRelax, expected.frozenRelax, file: file, line: line)
        XCTAssertEqual(actual.spelling, expected.spelling, file: file, line: line)
    }

    func testPhysicalGroupRunsKeepTheSingleTokenSpellingAndSource() throws {
        let long = String(repeating: "Ab.9", count: 540)
        for body in [#"ab{cd{ef}}g"#, "a b  c   d", "abc%end\nNEXT", "ASCIIé漢<>XYZ",
                     #"ab^^41cde\test^^2fUVW"#, #"ABC$XYZ&DEF#1!GHI"#, long] {
            let source = "{" + body + "}Z"
            let reader = TeXReader(file: "file.tex", text: source, firstLine: 5)
            let engine = job([], ordinaryReads: false)
            engine.frames = [TeXFrame(reader, restoreAt: nil)]
            engine.state.categories["!"] = 13
            let tokens = try engine.argument()
            let sequential = TeXReader(file: "file.tex", text: source, firstLine: 5)
            func next() throws -> TeXToken {
                try XCTUnwrap(sequential.next(categories: engine.state.categories))
            }
            _ = try next()
            for actual in tokens { sameToken(actual, try next()) }
            let closing = try next()
            XCTAssertEqual(closing.symbol, .character("}", 2))
            XCTAssertEqual(reader.lastInputPoint, closing.point)
            XCTAssertEqual(engine.point, closing.point)
            sameToken(try XCTUnwrap(engine.raw()), try next())
            if body == long {
                XCTAssertLessThan(engine.steps, 20)
                let distance = ExecutionSteps.pollInterval - (tokens.count + 3) % ExecutionSteps.pollInterval
                XCTAssertEqual(engine.cancellationCheckAt - engine.steps, distance)
            }
        }
    }

    func testPhysicalGroupChecksLimitsBeforeReadingTheNextCharacter() throws {
        for remaining in 1...4 {
            let engine = job([], ordinaryReads: false)
            let reader = TeXReader(file: "file.tex", text: "{ABCDE}")
            engine.frames = [TeXFrame(reader, restoreAt: nil)]
            _ = try engine.raw()
            engine.steps = EngineJob.baseStepLimit - remaining
            XCTAssertThrowsError(try engine.groupBody()) { error in
                XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
            XCTAssertEqual(reader.lastInputPoint.column, remaining)
            XCTAssertEqual(try reader.next()?.point.column, remaining + 1)
        }
    }

    func testPhysicalGroupRunCostDoesNotDependOnPollPhase() throws {
        for distance in [1, 2, 8, 9, 10, 30, 1024] {
            let engine = job([], ordinaryReads: false)
            let reader = TeXReader(file: "file.tex", text: "{abcdefgh}Q")
            engine.frames = [TeXFrame(reader, restoreAt: nil)]
            _ = try engine.raw()
            engine.steps = EngineJob.baseStepLimit - ExecutionSteps.pollInterval - 1
            engine.cancellationCheckAt = engine.steps + distance
            XCTAssertEqual(try engine.groupBody().count, 8)
            XCTAssertEqual(engine.steps, EngineJob.baseStepLimit - ExecutionSteps.pollInterval + 1)
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps, distance > 9 ? distance - 9 :
                           distance - 9 + ExecutionSteps.pollInterval)
            XCTAssertEqual(try reader.next()?.symbol, .character("Q", 11))
        }
    }

    func testPhysicalGroupKeepsTheNextCancellationSite() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let reader = TeXReader(file: "file.tex", text: "{abcdefghi}")
            engine.frames = [TeXFrame(reader, restoreAt: nil)]
            _ = try engine.raw()
            engine.cancellationCheckAt = 6
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try engine.groupBody(); XCTFail("Cancelled scanner completed") }
            catch is CancellationError {
                XCTAssertEqual(reader.lastInputPoint.column, 5)
                XCTAssertEqual(engine.point, reader.lastInputPoint)
                XCTAssertEqual(try reader.next()?.symbol, .character("e", 11))
            }
        }
        try await task.value
    }

    func testNestedGroupsKeepExactTokensAcrossSplicesAndFrameEnds() throws {
        let opening = token("{", category: 1), closing = token("}", category: 2, column: 9)
        let unusual = TeXToken(symbol: .active("!"), point: SourcePoint(file: "active.tex", line: 5, column: 4),
                               protected: true, frozenRelax: true, spelling: .utf8Scalar)
        let body = [opening, token("A"), closing, unusual, token("\u{00E9}")]
        let fast = job([closing, token("Z")], ordinaryReads: false)
        let slow = job([closing, token("Z")], ordinaryReads: true)
        for engine in [fast, slow] {
            engine.frames.append(TeXFrame(TeXTokenSplice(prefix: body[..<2], argument: body[2..<4], suffix: body[4...])))
        }
        let actual = try fast.groupBody(), expected = try slow.groupBody()
        XCTAssertEqual(actual.count, expected.count)
        for (a, b) in zip(actual, expected) { sameToken(a, b) }
        XCTAssertEqual(fast.steps, slow.steps)
        XCTAssertEqual(fast.point, slow.point)
        XCTAssertEqual(fast.frames.map(\.cursor), slow.frames.map(\.cursor))
        sameToken(try XCTUnwrap(fast.raw()), try XCTUnwrap(slow.raw()))
    }

    func testUnindexedRunsPreserveBracesSpellingAndPollPhase() throws {
        let open = token("{", category: 1), close = token("}", category: 2, column: 80)
        let run = (1...20).map { token("a", column: $0) }
        let body = run + [open] + run + [close] + run
        for phase in [1, 3, 19, 20, 21, 22, 40, 41, 42, 43, 61, 62, 63, 64] {
            let fast = job(body + [close, token("Z")], ordinaryReads: false)
            let slow = job(body + [close, token("Z")], ordinaryReads: true)
            fast.cancellationCheckAt = phase
            slow.cancellationCheckAt = phase
            let actual = try fast.groupBody(), expected = try slow.groupBody()
            XCTAssertEqual(actual.count, body.count)
            for (a, b) in zip(actual, expected) { sameToken(a, b) }
            XCTAssertEqual(fast.point, close.point)
            XCTAssertEqual(fast.frames.last?.cursor, body.count + 1)
            XCTAssertEqual(fast.steps, 6)
            XCTAssertEqual(slow.steps, body.count + 1)
            XCTAssertEqual(fast.execution.untilPoll, slow.execution.untilPoll)
            sameToken(try XCTUnwrap(fast.raw()), try XCTUnwrap(slow.raw()))
        }
    }

    func testUnindexedRunsStopForBalancedSubstitutionsAndTightBudgets() throws {
        let letters = (1...80).map { token("A", column: $0) }
        let close = token("}", category: 2, column: 81)
        let fast = job(letters + [close], ordinaryReads: false)
        let frame = try XCTUnwrap(fast.frames.last)
        frame.retainBalancedArgument(Array(letters[20..<60]), index: 1, offset: 20,
                                     balanced: 1, paragraphFree: 1)
        let result = try fast.groupBody()
        XCTAssertEqual(result.count, letters.count)
        for (actual, expected) in zip(result, letters) { sameToken(actual, expected) }
        XCTAssertEqual(fast.steps, 4) // prefix, argument, suffix, close
        for ordinary in [false, true] {
            let limited = job(letters + [close], ordinaryReads: ordinary)
            limited.steps = EngineJob.baseStepLimit - 30
            limited.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try limited.groupBody()) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(limited.frames.last?.cursor, 29)
            XCTAssertEqual(limited.point, letters[28].point)
        }
    }

    func testParagraphAndLoaderFailuresKeepTheirReadPosition() throws {
        let point = SourcePoint(file: "failure.tex", line: 9, column: 17)
        for symbol in [TeXSymbol.control("par"), .loaderBoundary] {
            let tokens = [token("A"), token("B", column: 2), TeXToken(symbol: symbol, point: point), token("}", category: 2)]
            let fast = job(tokens, ordinaryReads: false), slow = job(tokens, ordinaryReads: true)
            var errors: [String] = []
            for engine in [fast, slow] {
                do { _ = try engine.groupBody(allowParagraph: false); XCTFail("Invalid argument was accepted") }
                catch { errors.append(String(describing: error)) }
            }
            XCTAssertEqual(errors.count, 2)
            XCTAssertEqual(errors.first, errors.last)
            XCTAssertEqual(fast.point, point)
            XCTAssertEqual(fast.point, slow.point)
            XCTAssertEqual(fast.steps, 2) // AB, then the failing token
            XCTAssertEqual(slow.steps, 3)
            XCTAssertEqual(fast.execution.untilPoll, slow.execution.untilPoll)
            XCTAssertEqual(fast.frames.map(\.cursor), slow.frames.map(\.cursor))
        }
    }

    func testExecutionAndGroupLimitsFailBeforeTheSameNextToken() throws {
        let tokens = (1...4).map { token("A", column: $0) } + [token("}", category: 2, column: 5)]
        let fast = job(tokens, ordinaryReads: false), slow = job(tokens, ordinaryReads: true)
        for engine in [fast, slow] {
            engine.steps = EngineJob.baseStepLimit - 5
            engine.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try engine.groupBody()) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
            XCTAssertEqual(engine.frames.last?.cursor, 4)
            XCTAssertEqual(engine.point, tokens[3].point)
        }

        let prefix = Array(repeating: token("P"), count: 249_998)
        for ordinary in [false, true] {
            let engine = job(tokens, ordinaryReads: ordinary)
            XCTAssertThrowsError(try engine.groupBody(startingWith: prefix)) {
                XCTAssertTrue(String(describing: $0).contains("TeX group is too large"))
            }
            XCTAssertEqual(engine.steps, 2)
            XCTAssertEqual(engine.frames.last?.cursor, 2)
            XCTAssertEqual(engine.point, tokens[1].point)
        }
    }

    func testOptionCompletionBoundaryIsNotSkipped() throws {
        let fast = job([token("}", category: 2)], ordinaryReads: false)
        let slow = job([token("}", category: 2)], ordinaryReads: true)
        for engine in [fast, slow] {
            let body = TeXFrame([token("A")])
            body.endsOptionBody = true
            engine.frames.append(body)
            XCTAssertThrowsError(try engine.groupBody()) {
                XCTAssertTrue(String(describing: $0).contains("Incomplete balanced group at loader boundary"))
            }
            XCTAssertEqual(engine.frames.count, 2)
            XCTAssertEqual(body.cursor, 1)
            XCTAssertFalse(body.endsOptionBody)
        }
        XCTAssertEqual(fast.steps, slow.steps)
        XCTAssertEqual(fast.point, slow.point)
    }

    func testCancellationStopsAtTheExistingReadCheckpoint() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let tokens = (1...10).map { TeXToken(symbol: .character("A", 11), point: SourcePoint(file: "argument.tex", line: 1, column: $0)) }
            engine.frames = [TeXFrame(tokens)]
            engine.cancellationCheckAt = 3
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try engine.groupBody(); XCTFail("Cancelled scanner completed") }
            catch is CancellationError {
                XCTAssertEqual(engine.steps, 3)
                XCTAssertEqual(engine.frames.last?.cursor, 2)
                XCTAssertEqual(engine.point, tokens[1].point)
            }
        }
        try await task.value
    }

    func testExpiredDeadlineStopsAtTheExistingReadCheckpoint() throws {
        let tokens = (1...10).map { token("A", column: $0) }
        let engine = job(tokens, ordinaryReads: false)
        engine.cancellationCheckAt = 3
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try engine.groupBody()
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(engine.steps, 3)
        XCTAssertEqual(engine.frames.last?.cursor, 2)
        XCTAssertEqual(engine.point, tokens[1].point)
    }
}
