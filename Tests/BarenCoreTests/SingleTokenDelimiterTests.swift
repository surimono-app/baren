import Foundation
import XCTest
@testable import BarenCore

final class SingleTokenDelimiterTests: XCTestCase {
    private func token(_ symbol: TeXSymbol, column: Int) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "argument.tex", line: 7, column: column))
    }

    private func character(_ value: Unicode.Scalar, category: Int = 11, column: Int) -> TeXToken {
        token(.character(value, category), column: column)
    }

    private func job(_ tokens: [TeXToken]) -> EngineJob {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        engine.frames = [TeXFrame(tokens)]
        engine.point = SourcePoint(file: "call.tex", line: 2, column: 3)
        engine.restrictedScanDepth = 1
        return engine
    }

    private func sameToken(_ actual: TeXToken, _ expected: TeXToken,
                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.symbol, expected.symbol, file: file, line: line)
        XCTAssertEqual(actual.point, expected.point, file: file, line: line)
        XCTAssertEqual(actual.protected, expected.protected, file: file, line: line)
        XCTAssertEqual(actual.frozenRelax, expected.frozenRelax, file: file, line: line)
        XCTAssertEqual(actual.spelling, expected.spelling, file: file, line: line)
        XCTAssertEqual(actual.alignmentEnd, expected.alignmentEnd, file: file, line: line)
        XCTAssertEqual(actual.alignmentRead, expected.alignmentRead, file: file, line: line)
    }

    func testNestedGroupsAndTokenMetadataSurviveUntilTheLiteralDelimiter() throws {
        let delimiter = token(.control("Stop"), column: 10)
        var unusual = token(.active("!"), column: 3)
        unusual.protected = true; unusual.frozenRelax = true; unusual.spelling = .utf8Scalar
        let expected = [character("A", column: 1), character("{", category: 1, column: 2),
                        unusual, delimiter, character("}", category: 2, column: 5)]
        let tail = character("Z", column: 11)
        let engine = job(expected + [delimiter, tail])
        let actual = try engine.delimitedArgument([delimiter], allowParagraph: true)
        XCTAssertEqual(actual.count, expected.count)
        for (a, b) in zip(actual, expected) { sameToken(a, b) }
        XCTAssertEqual(engine.steps, expected.count + 1)
        XCTAssertEqual(engine.frames.last?.cursor, expected.count + 1)
        XCTAssertEqual(engine.point, delimiter.point)
        sameToken(try XCTUnwrap(engine.raw()), tail)
    }

    func testOneOuterGroupIsStrippedAndAnEmptyArgumentIsRetained() throws {
        let delimiter = character("!", category: 12, column: 5)
        let content = character("A", column: 2)
        let engine = job([character("{", category: 1, column: 1), content,
                          character("}", category: 2, column: 3), delimiter, delimiter])
        let result = try engine.delimitedArgument([delimiter], allowParagraph: false)
        XCTAssertEqual(result.count, 1)
        sameToken(try XCTUnwrap(result.first), content)
        XCTAssertTrue(try engine.delimitedArgument([delimiter], allowParagraph: false).isEmpty)
        XCTAssertEqual(engine.steps, 5)
    }

    func testDelimiterIdentityUsesTheSymbolInsteadOfItsLiveMeaning() throws {
        let delimiter = character("!", category: 12, column: 3)
        let letter = character("!", category: 11, column: 1)
        let alias = token(.control("Alias"), column: 2)
        let engine = job([letter, alias, delimiter])
        engine.assign(alias.symbol, .alias(delimiter.symbol), global: false)
        let result = try engine.delimitedArgument([delimiter], allowParagraph: false)
        XCTAssertEqual(result.count, 2)
        sameToken(result[0], letter); sameToken(result[1], alias)
    }

    func testParagraphDelimiterMatchesBeforeTheNonLongParagraphCheck() throws {
        let paragraph = token(.control("par"), column: 2)
        let first = character("A", column: 1)
        let allowed = job([first, paragraph])
        let result = try allowed.delimitedArgument([paragraph], allowParagraph: false)
        sameToken(try XCTUnwrap(result.first), first)
        let rejected = job([character("{", category: 1, column: 1), paragraph,
                            character("}", category: 2, column: 3), paragraph])
        XCTAssertThrowsError(try rejected.delimitedArgument([paragraph], allowParagraph: false)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument was complete"))
        }
        XCTAssertEqual(rejected.point, paragraph.point)
        XCTAssertEqual(rejected.frames.last?.cursor, 2)
    }

    func testAnOuterDelimiterIsStillRejectedByTheOrdinaryReader() throws {
        let outer = token(.control("Outer"), column: 2)
        let engine = job([character("A", column: 1), outer])
        engine.assign(outer.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: [],
                                                   optionalFirst: nil, isOuter: true)), global: false)
        XCTAssertThrowsError(try engine.delimitedArgument([outer], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence while scanning"))
        }
        XCTAssertEqual(engine.point, outer.point)
        XCTAssertEqual(engine.frames.last?.cursor, 2)
    }

    func testOpeningBraceDelimiterKeepsAlignmentReadAccounting() throws {
        let delimiter = character("{", category: 1, column: 2)
        let engine = job([character("A", column: 1), delimiter])
        let entry = PrimitiveAlignmentEntry(after: [])
        entry.identifier = 42
        entry.begin(group: 0, scan: 1, stream: 0)
        engine.primitiveAlignmentEntry = entry
        let result = try engine.delimitedArgument([delimiter], allowParagraph: true)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].alignmentRead, 42)
        XCTAssertEqual(entry.braces, 0)
        XCTAssertEqual(engine.steps, 2)
    }

    func testUnindexedRunsRetainTheirTokensAndTheNextPollAcrossTwoBatches() throws {
        let interval = ExecutionSteps.pollInterval
        let body = (1...(interval + 3)).map { character("A", column: $0) }
        let stop = token(.control("Stop"), column: body.count + 1)
        for poll in [1, 2, 3, interval - 1, interval] {
            let engine = job(body + [stop])
            engine.cancellationCheckAt = poll
            let result = try engine.delimitedArgument([stop], allowParagraph: false)
            XCTAssertEqual(result.count, body.count)
            for (a, b) in zip(result, body) { sameToken(a, b) }
            XCTAssertEqual(engine.steps, 3)
            XCTAssertEqual(engine.execution.untilPoll, poll > 4 ? poll - 4 : interval + poll - 4)
            XCTAssertEqual(engine.point, stop.point)
        }
    }

    func testLiteralBatchStopsBeforeTheFirstPotentialDelimiterAndAtTheStepLimit() throws {
        let stop = character("!", category: 12, column: 4)
        let body = [character("A", column: 1), character("!", column: 2), character("B", column: 3)]
        let engine = job(body + [stop, stop])
        let result = try engine.delimitedArgument([stop], allowParagraph: true)
        XCTAssertEqual(result.map(\.symbol), body.map(\.symbol))
        XCTAssertEqual(engine.steps, 2)
        XCTAssertEqual(engine.frames.last?.cursor, 4)

        let exact = job(body + [stop])
        exact.steps = EngineJob.baseStepLimit - 1 - (body.count + 1)
        exact.cancellationCheckAt = Int.max
        XCTAssertEqual(try exact.delimitedArgument([stop], allowParagraph: true).count, body.count)
        XCTAssertEqual(exact.steps, EngineJob.baseStepLimit - 3)
        XCTAssertEqual(exact.point, stop.point)

        let bounded = job(body + [stop])
        bounded.steps = EngineJob.baseStepLimit - 3
        bounded.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try bounded.delimitedArgument([stop], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(bounded.frames.last?.cursor, 2)
        XCTAssertEqual(bounded.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(bounded.point, body[1].point)
    }

    func testAnInteriorPollInTheSecondRunRetainsTheCommittedFirstRead() async throws {
        let task = Task.detached {
            let interval = ExecutionSteps.pollInterval
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let tokens = (1...(interval + 8)).map { TeXToken(symbol: .character("A", 11),
                point: SourcePoint(file: "two-runs.tex", line: 9, column: $0)) }
            engine.frames = [TeXFrame(tokens)]
            engine.cancellationCheckAt = interval + 2
            let stop = TeXToken(symbol: .control("Stop"), point: tokens.last!.point)
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try engine.delimitedArgument([stop], allowParagraph: true)
                XCTFail("Cancelled argument scanner completed")
            } catch is CancellationError {
                XCTAssertEqual(engine.steps, 3)
                XCTAssertEqual(engine.frames.last?.cursor, interval + 1)
                XCTAssertEqual(engine.point, tokens[interval].point)
            }
        }
        try await task.value
    }

    func testArgumentLengthAndExecutionBoundsStillApplyToEveryRead() throws {
        let item = character("A", column: 1)
        let delimiter = character("!", category: 12, column: 2)
        let accepted = job(Array(repeating: item, count: 249_999) + [delimiter])
        XCTAssertEqual(try accepted.delimitedArgument([delimiter], allowParagraph: true).count, 249_999)
        let rejected = job(Array(repeating: item, count: 250_000) + [delimiter])
        XCTAssertThrowsError(try rejected.delimitedArgument([delimiter], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("Runaway delimited macro argument"))
        }
        XCTAssertEqual(rejected.point, delimiter.point)
        XCTAssertEqual(rejected.frames.last?.cursor, 250_001)

        let bounded = job([item, delimiter])
        bounded.steps = EngineJob.baseStepLimit - 2
        bounded.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try bounded.delimitedArgument([delimiter], allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(bounded.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(bounded.frames.last?.cursor, 1)
        XCTAssertEqual(bounded.point, item.point)
    }

    func testEndOfInputAndOptionCompletionKeepTheirOrdinaryFailures() throws {
        let delimiter = character("!", category: 12, column: 2)
        for optionBoundary in [false, true] {
            let item = character("A", column: 1)
            let engine = job([item])
            let frame = try XCTUnwrap(engine.frames.last)
            frame.endsOptionBody = optionBoundary
            XCTAssertThrowsError(try engine.delimitedArgument([delimiter], allowParagraph: true)) {
                let expected = optionBoundary ? "Incomplete delimited macro argument at loader boundary"
                    : "Unexpected end of input while reading delimited macro argument"
                XCTAssertTrue(String(describing: $0).contains(expected))
            }
            XCTAssertEqual(frame.cursor, 1)
            XCTAssertEqual(engine.point, item.point)
        }
    }

    func testMultiTokenOverlapsKeepTheExistingPrefixTableBehavior() throws {
        let delimiter = Array("aabab".unicodeScalars).enumerated().map { character($0.element, column: $0.offset + 1) }
        let input = Array("aaaababZ".unicodeScalars).enumerated().map { character($0.element, column: $0.offset + 10) }
        let engine = job(input)
        let result = try engine.delimitedArgument(delimiter, allowParagraph: true)
        XCTAssertEqual(result.map { $0.symbol.literal ?? "" }.joined(), "aa")
        XCTAssertEqual(engine.steps, delimiter.count + 7)
        sameToken(try XCTUnwrap(engine.raw()), input.last!)
    }

    func testExpiredDeadlineIsCheckedByTheOrdinaryTokenReads() throws {
        let tokens = (1...10).map { character("A", column: $0) }
        let engine = job(tokens)
        engine.cancellationCheckAt = 3
        let delimiter = character("!", category: 12, column: 11)
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try engine.delimitedArgument([delimiter], allowParagraph: true)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(engine.steps, 3)
        XCTAssertEqual(engine.frames.last?.cursor, 2)
        XCTAssertEqual(engine.point, tokens[1].point)
    }

    func testCancellationIsCheckedByTheOrdinaryTokenReads() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let tokens = (1...10).map { TeXToken(symbol: .character("A", 11),
                point: SourcePoint(file: "argument.tex", line: 7, column: $0)) }
            engine.frames = [TeXFrame(tokens)]
            engine.cancellationCheckAt = 3
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try engine.delimitedArgument([TeXToken(symbol: .character("!", 12), point: tokens.last!.point)], allowParagraph: true)
                XCTFail("Cancelled argument scanner completed")
            } catch is CancellationError {
                XCTAssertEqual(engine.steps, 3)
                XCTAssertEqual(engine.frames.last?.cursor, 2)
                XCTAssertEqual(engine.point, tokens[1].point)
            }
        }
        try await task.value
    }
}
