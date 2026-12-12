import Foundation
import XCTest
@testable import BarenCore

final class BalancedArgumentGroupTests: XCTestCase {
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private func token(_ symbol: TeXSymbol, column: Int = 1, file: String = "body.tex") -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: file, line: 9, column: column))
    }
    private func character(_ value: Unicode.Scalar, category: Int = 11, column: Int = 1) -> TeXToken {
        token(.character(value, category), column: column)
    }
    private func parameter(_ index: Int) -> [TeXToken] {
        [character("#", category: 6), character(Unicode.Scalar(48 + index)!, category: 12)]
    }
    private func braces(_ contents: [TeXToken]) -> [TeXToken] {
        [character("{", category: 1)] + contents + [character("}", category: 2)]
    }
    private func same(_ actual: [TeXToken], _ expected: [TeXToken], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, b) in zip(actual, expected) {
            XCTAssertEqual(a.symbol, b.symbol, file: file, line: line)
            XCTAssertEqual(a.point, b.point, file: file, line: line)
            XCTAssertEqual(a.protected, b.protected, file: file, line: line)
            XCTAssertEqual(a.frozenRelax, b.frozenRelax, file: file, line: line)
            XCTAssertEqual(a.spelling, b.spelling, file: file, line: line)
            XCTAssertEqual(a.alignmentEnd, b.alignmentEnd, file: file, line: line)
            XCTAssertEqual(a.alignmentRead, b.alignmentRead, file: file, line: line)
        }
    }
    private func prepare(body: [TeXToken], arguments: [[TeXToken]], isLong: Bool = false,
                         delimiters: [[TeXToken]]? = nil) throws -> EngineJob {
        let engine = job()
        var input: [TeXToken] = []
        let separators = delimiters ?? arguments.map { _ in [] }
        for (argument, delimiter) in zip(arguments, separators) {
            input += delimiter.isEmpty ? braces(argument) : argument + delimiter
        }
        engine.frames = [TeXFrame(input)]
        try engine.macroCall(TeXMacro(prefix: [], delimiters: separators, body: body,
                                     optionalFirst: nil, isLong: isLong))
        return engine
    }
    private func flattenedCopy(of engine: EngineJob) throws -> EngineJob {
        let flat = job(), frame = try XCTUnwrap(engine.frames.last)
        flat.frames = [TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })]
        return flat
    }
    private func readGroup(_ engine: EngineJob, allowParagraph: Bool = true,
                           prefix: [TeXToken] = []) throws -> [TeXToken] {
        XCTAssertEqual(try engine.raw()?.symbol.category, 1)
        return try engine.groupBody(allowParagraph: allowParagraph, startingWith: prefix)
    }

    func testRepeatedArgumentsLiteralHashAndNestedGroupsRetainEveryTokenAttribute() throws {
        var unusual = token(.active("!"), column: 13, file: "argument.tex")
        unusual.protected = true; unusual.frozenRelax = true; unusual.spelling = .utf8Scalar
        unusual.alignmentRead = 71
        let first = [character("A"), unusual] + braces([character("B")])
        let second = [character("X", column: 7), character("Y", column: 8)]
        let body = braces([character("P")] + parameter(1) + braces(parameter(2))
                          + parameter(1) + [character("#", category: 6), character("#", category: 6)])
        let shared = try prepare(body: body, arguments: [first, second])
        let flat = try flattenedCopy(of: shared)
        XCTAssertEqual(shared.allocated, try XCTUnwrap(shared.frames.last).tokenCount)
        let before = shared.steps
        same(try readGroup(shared), try readGroup(flat))
        XCTAssertLessThan(shared.steps - before, flat.steps)
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testForwardingAndSingleSpliceUseTheSameVerifiedArguments() throws {
        for body in [parameter(1), [character("P")] + parameter(1) + [character("Q")]] {
            let contents = Array(repeating: character("A"), count: 32)
            let shared = try prepare(body: body, arguments: [contents])
            let flat = try flattenedCopy(of: shared)
            let closing = TeXFrame([character("}", category: 2)])
            shared.frames.insert(closing, at: 0)
            flat.frames.insert(TeXFrame([character("}", category: 2)]), at: 0)
            let before = shared.steps
            same(try shared.groupBody(), try flat.groupBody())
            XCTAssertLessThan(shared.steps - before, flat.steps)
            XCTAssertEqual(shared.allocated, 0)
        }
    }

    func testDelimiterArgumentsRetainGroupsAndOrdinaryTail() throws {
        let delimiter = character("!", category: 12)
        let a = [character("A")] + braces([delimiter, character("B")])
        let body = braces(parameter(1) + parameter(1)) + [character("Z", column: 99)]
        let shared = try prepare(body: body, arguments: [a], delimiters: [[delimiter]])
        let flat = try flattenedCopy(of: shared)
        same(try readGroup(shared), try readGroup(flat))
        same([try XCTUnwrap(shared.raw())], [try XCTUnwrap(flat.raw())])
        XCTAssertEqual(shared.point.column, 99)
    }

    func testLongArgumentParagraphIsRecheckedInANonLongConsumer() throws {
        let paragraph = token(.control("par"), column: 44)
        let body = braces(parameter(1) + parameter(1))
        for allowParagraph in [false, true] {
            let shared = try prepare(body: body, arguments: [[character("A"), paragraph, character("B")]], isLong: true)
            let flat = try flattenedCopy(of: shared)
            if allowParagraph {
                same(try readGroup(shared), try readGroup(flat))
            } else {
                for engine in [shared, flat] {
                    XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) {
                        XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument was complete"))
                    }
                    XCTAssertEqual(engine.point, paragraph.point)
                }
                XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
            }
        }
    }

    func testPartialParagraphDelimiterDoesNotClaimParagraphAbsence() throws {
        let paragraph = token(.control("par"), column: 44)
        let delimiter = [paragraph, character("!")]
        let argument = [character("A"), paragraph, character("B")]
        let shared = try prepare(body: braces(parameter(1) + parameter(1)), arguments: [argument], delimiters: [delimiter])
        let flat = try flattenedCopy(of: shared)
        for engine in [shared, flat] {
            XCTAssertThrowsError(try readGroup(engine, allowParagraph: false)) {
                XCTAssertTrue(String(describing: $0).contains("Paragraph ended before a non-long macro argument was complete"))
            }
            XCTAssertEqual(engine.point, paragraph.point)
        }
    }

    func testLaterOuterDefinitionAndSavedAliasAreCheckedAgain() throws {
        for global in [false, true] {
            for throughAlias in [false, true] {
                let value = token(.control(throughAlias ? "Saved" : "Later"), column: 27)
                let shared = try prepare(body: braces(parameter(1) + parameter(1)), arguments: [[character("A"), value]])
                let flat = try flattenedCopy(of: shared)
                for engine in [shared, flat] {
                    engine.beginGroup(.simple, semi: false)
                    engine.state.globalDefinitions = global ? 1 : 0
                    let outer = TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)
                    engine.assign(.control("Later"), .macro(outer), global: global)
                    if throughAlias {
                        engine.assign(.control("Saved"), engine.getMeaning(engine.controlToken("Later"))!, global: global)
                        engine.assign(.control("Later"), .alias(.control("relax")), global: global)
                    }
                    XCTAssertThrowsError(try readGroup(engine)) {
                        XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence while scanning"))
                    }
                    XCTAssertEqual(engine.point, value.point)
                }
                XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
            }
        }
    }

    func testAlignmentBraceReadsStayOnTheOrdinaryPath() throws {
        let shared = try prepare(body: braces(parameter(1) + parameter(1)),
                                 arguments: [[character("A")] + braces([character("B")])])
        let flat = try flattenedCopy(of: shared)
        for engine in [shared, flat] {
            let entry = PrimitiveAlignmentEntry(after: [])
            entry.identifier = 42; entry.begin(group: 0, scan: 0, stream: 0)
            engine.primitiveAlignmentEntry = entry
        }
        same(try readGroup(shared), try readGroup(flat))
        XCTAssertEqual(shared.primitiveAlignmentEntry?.braces, flat.primitiveAlignmentEntry?.braces)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testInternalReplacementHasNoUnverifiedBalanceProof() throws {
        let engine = job(), arg = [character("}", category: 2), character("Z")]
        try engine.installMacroReplacement(braces(parameter(1)), arguments: [arg])
        XCTAssertTrue(try XCTUnwrap(engine.frames.last).balancedArguments.isEmpty)
        XCTAssertTrue(try readGroup(engine).isEmpty)
        XCTAssertEqual(try engine.raw()?.symbol.literal, "Z")
    }

    func testOptionalFallbackAndBraceDelimiterHaveNoBalanceProof() throws {
        let optional = job()
        optional.frames = [TeXFrame([character("Z")])]
        let fallback = [character("}", category: 2), character("A")]
        try optional.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: braces(parameter(1)), optionalFirst: fallback))
        XCTAssertTrue(try XCTUnwrap(optional.frames.last).balancedArguments.isEmpty)
        XCTAssertTrue(try readGroup(optional).isEmpty)

        let opening = character("{", category: 1)
        let delimited = try prepare(body: braces(parameter(1)), arguments: [[character("A"), character("B")]],
                                    delimiters: [[opening]])
        XCTAssertTrue(try XCTUnwrap(delimited.frames.last).balancedArguments.isEmpty)
        XCTAssertEqual(try readGroup(delimited).count, 2)
    }

    func testFrameMutationInvalidatesArgumentProofAndBorrowedStorage() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [[character("A"), character("B")]])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertFalse(frame.balancedArguments.isEmpty)
        frame.tokens = braces([character("Z")]); frame.cursor = 0
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertEqual(try readGroup(engine).map { $0.symbol.literal ?? "" }.joined(), "Z")
    }

    func testGroupLengthBoundaryFallsBackToTheExactFailingToken() throws {
        let contents = (0..<10).map { character("A", column: $0 + 10) }
        let shared = try prepare(body: braces(parameter(1)), arguments: [contents])
        let flat = try flattenedCopy(of: shared)
        let prefix = Array(repeating: character("P"), count: 249_995)
        for engine in [shared, flat] {
            XCTAssertThrowsError(try readGroup(engine, prefix: prefix)) {
                XCTAssertTrue(String(describing: $0).contains("TeX group is too large"))
            }
        }
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
    }

    func testFragmentedParameterConstructionKeepsTheFiveMillionTokenCharge() throws {
        let engine = job()
        let contents = Array(repeating: character("A"), count: 100)
        engine.frames = [TeXFrame(braces(contents))]
        engine.allocated = 4_999_999
        // More than 64 slices retain a real materialized replacement. Its
        // charge is still enforced; bounded shared slices have separate tests.
        let body = (0..<65).flatMap { _ in parameter(1) }
        XCTAssertThrowsError(try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]],
            body: braces(body), optionalFirst: nil))) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(engine.allocated, 5_006_501)
    }

    func testCopyWorkStillHonorsTheExecutionLimit() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [Array(repeating: character("A"), count: 3072)])
        _ = try engine.raw()
        engine.steps = EngineJob.baseStepLimit - 2
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try engine.groupBody()) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(engine.frames.last?.cursor, 1025)
    }

    func testArgumentFrameReturnActionsAreNotConsumedByTheCopy() throws {
        // Use a separately scanned argument to retain a real proof while the
        // incomplete enclosing group still owns its option-return boundary.
        let second = try prepare(body: [character("{", category: 1)] + parameter(1),
                                 arguments: [[character("A"), character("B")]])
        let secondFrame = try XCTUnwrap(second.frames.last)
        secondFrame.endsOptionBody = true
        XCTAssertThrowsError(try readGroup(second)) {
            XCTAssertTrue(String(describing: $0).contains("Incomplete balanced group at loader boundary"))
        }
        XCTAssertEqual(secondFrame.cursor, secondFrame.tokenCount)
        XCTAssertFalse(secondFrame.endsOptionBody)
    }

    func testExpiredDeadlineStopsBeforeCopyingAnArgument() throws {
        let engine = try prepare(body: braces(parameter(1)), arguments: [Array(repeating: character("A"), count: 2048)])
        _ = try engine.raw()
        let frame = try XCTUnwrap(engine.frames.last), point = engine.point
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try engine.groupBody()
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(frame.cursor, 1)
        XCTAssertEqual(engine.point, point)
    }

    func testCancellationIsCheckedBeforeAnArgumentCopy() async throws {
        let ready = AsyncStream<Void>.makeStream(), resume = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let point = SourcePoint(file: "input.tex", line: 1, column: 1)
            let open = TeXToken(symbol: .character("{", 1), point: point)
            let close = TeXToken(symbol: .character("}", 2), point: point)
            let argument = Array(repeating: TeXToken(symbol: .character("A", 11), point: point), count: 2048)
            engine.frames = [TeXFrame([open] + argument + [close])]
            try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: [open,
                TeXToken(symbol: .character("#", 6), point: point),
                TeXToken(symbol: .character("1", 12), point: point), close], optionalFirst: nil))
            _ = try engine.raw()
            engine.cancellationCheckAt = Int.max
            ready.continuation.yield(()); ready.continuation.finish(); resume.wait()
            do { _ = try engine.groupBody(); XCTFail("Cancelled argument copy completed") }
            catch is CancellationError { XCTAssertEqual(engine.frames.last?.cursor, 1) }
        }
        for await _ in ready.stream { break }
        task.cancel(); resume.signal()
        try await task.value
    }
    func testBalancedSegmentLookupHandlesLiteralGapsAndCursorRewinds() throws {
        let frame = TeXFrame(Array(repeating: character("X"), count: 300))
        let argument = BalancedMacroArgument(tokens: [character("A"), character("B")], paragraphFree: true)
        frame.balancedArguments = [203: argument, 11: argument, 101: argument]
        for (cursor, next) in [(0, 11), (11, 101), (102, 203), (203, 300), (250, 300), (10, 11)] {
            XCTAssertEqual(frame.nextBalancedArgumentStart(after: cursor), next)
        }
        frame.tokens = [character("Z")]
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertEqual(frame.nextBalancedArgumentStart(after: 0), 1)

        // Near the invocation limit, each literal comma separates two-token
        // argument ranges. A range-table rescan per comma would be quadratic.
        let occurrences = 80_000
        var body: [TeXToken] = []
        for _ in 0..<occurrences { body += parameter(1) + [character(",", category: 12)] }
        let shared = try prepare(body: braces(body), arguments: [[character("A"), character("B")]])
        let flat = try flattenedCopy(of: shared)
        XCTAssertEqual(shared.frames.last?.balancedArguments.count, occurrences)
        XCTAssertEqual(shared.allocated, occurrences * 3 + 2)
        let actual = try readGroup(shared), expected = try readGroup(flat)
        XCTAssertEqual(actual.count, occurrences * 3)
        XCTAssertEqual(actual.count, expected.count)
        XCTAssertTrue(zip(actual, expected).allSatisfy { $0.symbol == $1.symbol && $0.point == $1.point })
        XCTAssertEqual(shared.point, flat.point)
        XCTAssertEqual(shared.frames.last?.cursor, flat.frames.last?.cursor)
        XCTAssertEqual(shared.allocated, occurrences * 3 + 2)
    }

}
