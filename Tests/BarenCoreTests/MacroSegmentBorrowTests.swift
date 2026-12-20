import Foundation
import XCTest
@testable import BarenCore

final class MacroSegmentBorrowTests: XCTestCase {
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private func character(_ value: Unicode.Scalar, category: Int = 11, file: String = "body.tex", column: Int = 1) -> TeXToken {
        TeXToken(symbol: .character(value, category), point: SourcePoint(file: file, line: 9, column: column))
    }
    private func parameter(_ index: Int) -> [TeXToken] {
        [character("#", category: 6), character(Unicode.Scalar(48 + index)!, category: 12)]
    }
    private func braces(_ value: [TeXToken]) -> [TeXToken] {
        [character("{", category: 1)] + value + [character("}", category: 2)]
    }
    private func same(_ actual: TeXToken, _ expected: TeXToken, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.symbol, expected.symbol, file: file, line: line)
        XCTAssertEqual(actual.point, expected.point, file: file, line: line)
        XCTAssertEqual(actual.protected, expected.protected, file: file, line: line)
        XCTAssertEqual(actual.frozenRelax, expected.frozenRelax, file: file, line: line)
        XCTAssertEqual(actual.spelling, expected.spelling, file: file, line: line)
        XCTAssertEqual(actual.alignmentEnd, expected.alignmentEnd, file: file, line: line)
        XCTAssertEqual(actual.alignmentRead, expected.alignmentRead, file: file, line: line)
    }
    private func same(_ actual: [TeXToken], _ expected: [TeXToken], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, b) in zip(actual, expected) { same(a, b, file: file, line: line) }
    }

    func testBodyIdentityDoesNotReplaceMeaningComparison() throws {
        let engine = job()
        var buffer = [character("A"), character("B")]
        let original = TeXMacro(prefix: [], delimiters: [[]], body: buffer, optionalFirst: nil)
        var other = original
        func equal() -> Bool {
            engine.sameMeaning(.macro(original), .macro(other),
                               leftSymbol: .control("a"), rightSymbol: .control("b"))
        }

        XCTAssertTrue(original.body.sharesTokens(with: other.body))
        XCTAssertTrue(equal())
        other.isLong = true
        XCTAssertFalse(equal())
        other = original
        other.delimiters = [[character("Q")]]
        XCTAssertFalse(equal())
        other = original
        other.optionalFirst = [character("O")]
        XCTAssertFalse(equal())

        other = original
        buffer[0] = character("A", file: "separate.tex")
        other.body = TeXMacroBody(buffer)
        XCTAssertFalse(original.body.sharesTokens(with: other.body))
        XCTAssertTrue(equal())
        try other.editBody(in: engine) { $0[0] = character("C") }
        XCTAssertFalse(equal())
        XCTAssertEqual(original.body[0].symbol, .character("A", 11))
    }

    func testBodyIdentityOnlySharesTheSameImmutableSegmentList() {
        let source = [character("a"), character("b"), character("c")]
        let slices = [source[1...], source[..<1]]
        let segments = TeXTokenSegments(slices)
        let body = TeXMacroBody(segments)
        XCTAssertTrue(body.sharesTokens(with: TeXMacroBody(segments)))
        XCTAssertFalse(body.sharesTokens(with: TeXMacroBody(TeXTokenSegments(slices.reversed()))))
        XCTAssertFalse(body.sharesTokens(with: TeXMacroBody(Array(body))))
        XCTAssertFalse(TeXMacroBody([]).sharesTokens(with: body))
    }

    func testSlicesShareBodyAndRepeatedArgumentsWithoutFlattening() throws {
        let engine = job()
        var unusual = character("!", category: 13, file: "argument.tex", column: 17)
        unusual.protected = true; unusual.frozenRelax = true; unusual.spelling = .utf8Scalar
        unusual.alignmentEnd = true; unusual.alignmentRead = 71
        var first = Array(repeating: character("X", file: "argument.tex"), count: 32)
        first[7] = unusual
        var second = Array(repeating: character("Y", file: "second.tex"), count: 16)
        var body = [character("A")] + parameter(1) + [character("B")]
        body += parameter(2) + [character("C")] + parameter(1) + [character("D")]
        let expected = try engine.replacingParameters(in: body, arguments: [first, second])
        engine.expansion = .init(allocated: 5_000_000)
        try engine.installMacroReplacement(body, arguments: [first, second])
        let frame = try XCTUnwrap(engine.frames.last), segments = try XCTUnwrap(frame.segmentedTokens)
        XCTAssertTrue(frame.tokens.isEmpty)
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertEqual(engine.expansion.allocated, 5_000_000)
        XCTAssertEqual(engine.frames.count, 1)
        XCTAssertEqual(segments.slices.count, 7)
        first.withUnsafeBufferPointer { original in
            segments.slices[1].withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
            segments.slices[5].withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        second.withUnsafeBufferPointer { original in
            segments.slices[3].withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        body.withUnsafeBufferPointer { original in
            segments.slices[0].withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        first[7] = engine.controlToken("par"); second[0] = engine.controlToken("relax")
        body[0] = engine.controlToken("relax")
        var copiedSlice = segments.slices[1]
        copiedSlice[copiedSlice.startIndex + 7] = engine.controlToken("relax")
        same((0..<frame.tokenCount).map { frame.token(at: $0) }, expected)
    }

    func testEscapedParameterRetainsTheSecondMarkerAndAllAttributes() throws {
        let engine = job()
        var second = character("!", category: 6, file: "second-marker.tex", column: 43)
        second.protected = true; second.spelling = .utf8Scalar; second.alignmentRead = 19
        let prefix = Array(repeating: character("A"), count: 40)
        let body = prefix + [character("#", category: 6), second] + parameter(1) + parameter(1)
        let argument = Array(repeating: character("B"), count: 12)
        let expected = try engine.replacingParameters(in: body, arguments: [argument])
        try engine.installMacroReplacement(body, arguments: [argument])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        same(frame.token(at: 40), second)
        same((0..<frame.tokenCount).map { frame.token(at: $0) }, expected)
        XCTAssertEqual(engine.expansion.allocated, 0)
    }

    func testEmptyArgumentsAndCursorRewindsKeepExactRawReadsAndSteps() throws {
        for emptyIndex in 0..<3 {
            var arguments = (0..<3).map { index in
                Array(repeating: character(Unicode.Scalar(65 + index)!, column: index + 5), count: 24)
            }
            arguments[emptyIndex] = []
            let body = parameter(3) + [character("/")] + parameter(1) + parameter(2) + parameter(3)
            let engine = job(), flat = job()
            let expected = try flat.replacingParameters(in: body, arguments: arguments)
            try engine.installMacroReplacement(body, arguments: arguments); try flat.push(expected)
            let frame = try XCTUnwrap(engine.frames.last)
            XCTAssertNotNil(frame.segmentedTokens)
            for index in [0, expected.count - 1, 1, expected.count / 2, 0] {
                same(frame.token(at: index), expected[index])
            }
            while let value = try flat.raw() { same(try XCTUnwrap(engine.raw()), value) }
            XCTAssertNil(try engine.raw())
            XCTAssertEqual(engine.steps, flat.steps)
        }
    }

    func testLiteralRunsCrossSegmentsAndRespectSourceFiles() throws {
        for otherFile in [false, true] {
            let engine = job(), body = [character("A")] + parameter(1) + [character("C")] + parameter(2) + [character("E")]
            let first = Array(repeating: character("B"), count: 16)
            let second = Array(repeating: character("D", file: otherFile ? "other.tex" : "body.tex"), count: 16)
            try engine.installMacroReplacement(body, arguments: [first, second])
            let frame = try XCTUnwrap(engine.frames.last)
            var text = ""
            let run = frame.appendLiteralRun(to: &text, after: body[0].point, categories: TeXCategories(), limit: 100)
            XCTAssertEqual(run?.count, otherFile ? 18 : 35)
            XCTAssertEqual(text, "A" + String(repeating: "B", count: 16) + "C" + (otherFile ? "" : String(repeating: "D", count: 16) + "E"))
            XCTAssertTrue(frame.tokens.isEmpty)
        }
    }

    func testSuspendedScannerRestoresTheSameSegmentedFrameAndCursor() throws {
        let engine = job(), argument = Array(repeating: character("B"), count: 24)
        try engine.installMacroReplacement([character("A")] + parameter(1) + parameter(1), arguments: [argument])
        let frame = try XCTUnwrap(engine.frames.last)
        for _ in 0..<20 { _ = try engine.raw() }
        let point = engine.point
        XCTAssertEqual(try engine.scanArgument([engine.controlToken("relax")]) { 42 }, 42)
        XCTAssertTrue(engine.frames.last === frame)
        XCTAssertEqual(frame.cursor, 20)
        XCTAssertEqual(engine.point, point)
        frame.cursor = 0
        same(try XCTUnwrap(engine.raw()), character("A"))
    }

    func testExistingBalanceProofHasIdenticalGroupReadsAndSteps() throws {
        let engine = job(), flat = job()
        let argument = Array(repeating: character("A"), count: 40) + braces([character("B")])
        engine.frames = [TeXFrame(braces(argument))]
        try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]],
            body: braces(parameter(1) + [character("/")] + parameter(1)), optionalFirst: nil))
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        let materialized = TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })
        materialized.balancedArguments = frame.balancedArguments
        flat.frames = [materialized]
        let before = engine.steps
        _ = try engine.raw(); _ = try flat.raw()
        same(try engine.groupBody(), try flat.groupBody())
        XCTAssertEqual(engine.steps - before, flat.steps)
        XCTAssertEqual(engine.point, flat.point)
        XCTAssertEqual(frame.cursor, materialized.cursor)
        XCTAssertEqual(engine.expansion.allocated, 0)
    }

    func testInternalArgumentsReceiveNoNewBalanceProof() throws {
        let engine = job(), flat = job()
        let first = Array(repeating: character("A"), count: 33) + [character("}", category: 2), character("Z")]
        let body = braces(parameter(1) + parameter(1))
        try engine.installMacroReplacement(body, arguments: [first])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        try flat.push(flat.replacingParameters(in: body, arguments: [first]))
        _ = try engine.raw(); _ = try flat.raw()
        same(try engine.groupBody(), try flat.groupBody())
        same(try XCTUnwrap(engine.raw()), try XCTUnwrap(flat.raw()))
        XCTAssertEqual(engine.point, flat.point)
    }

    func testInsertionBoundsStillApplyAtEveryParameterOccurrence() throws {
        let engine = job(), first = Array(repeating: character("A"), count: 249_999)
        let tail = Array(repeating: character("Z"), count: 3)
        try engine.installMacroReplacement(parameter(1) + parameter(2) + tail,
            arguments: [first, [character("B")]])
        XCTAssertNotNil(engine.frames.last?.segmentedTokens)
        XCTAssertEqual(engine.frames.last?.tokenCount, 250_003)
        let invalid = job()
        XCTAssertThrowsError(try invalid.installMacroReplacement(parameter(1) + tail + parameter(2),
            arguments: [first, []])) {
            XCTAssertTrue(String(describing: $0).contains("Macro invocation is too large"))
        }
        XCTAssertTrue(invalid.frames.isEmpty)
        XCTAssertThrowsError(try invalid.installMacroReplacement(tail + [character("#", category: 6)], arguments: [])) {
            XCTAssertTrue(String(describing: $0).contains("Trailing parameter marker"))
        }
        XCTAssertThrowsError(try invalid.installMacroReplacement(tail + parameter(9), arguments: [])) {
            XCTAssertTrue(String(describing: $0).contains("Invalid parameter in macro body"))
        }
    }

    func testShortBodyBoundIncludesRepeatedParametersAndLiteralTails() throws {
        for length in [14, 15, 16, 32] {
            let engine = job()
            let argument = Array(repeating: character("x"), count: length)
            let tail = [character("y"), character("z")]
            try engine.installMacroReplacement(parameter(1) + parameter(1) + tail, arguments: [argument])
            let frame = try XCTUnwrap(engine.frames.last)
            let expected = argument + argument + tail
            XCTAssertEqual(frame.segmentedTokens != nil, expected.count >= 32)
            XCTAssertEqual(engine.expansion.allocated, expected.count < 32 ? expected.count : 0)
            same((0..<frame.tokenCount).map { frame.token(at: $0) }, expected)
        }
    }

    func testForwardedFirstGroupCannotMutateANewerReadOfTheArgument() throws {
        let engine = job()
        let argument = Array(repeating: character("x"), count: 80)
        engine.frames = [TeXFrame(braces(argument))]
        let body = braces(parameter(1)) + braces(parameter(1) + [character("y")])
        try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: body, optionalFirst: nil))
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        _ = try engine.raw()
        var first = try engine.groupBody()
        same(first, argument)
        first[0] = character("z")
        _ = try engine.raw()
        same(try engine.groupBody(), argument + [character("y")])
        same(frame.token(at: 1), argument[0])
    }

    func testSmallAndFragmentedReplacementsKeepTheirRealAllocationCharge() throws {
        for count in [31, 32] {
            let engine = job()
            try engine.installMacroReplacement(parameter(1) + parameter(2), arguments: [
                Array(repeating: character("A"), count: 16), Array(repeating: character("B"), count: count - 16)])
            XCTAssertEqual(engine.frames.last?.segmentedTokens != nil, count == 32)
            XCTAssertEqual(engine.expansion.allocated, count == 32 ? 0 : count)
        }
        let argument = Array(repeating: character("A"), count: 16)
        for count in [64, 65] {
            let engine = job(), body = (0..<count).flatMap { _ in parameter(1) }
            engine.expansion = .init(allocated: 5_000_000)
            if count == 64 {
                try engine.installMacroReplacement(body, arguments: [argument])
                XCTAssertEqual(engine.frames.last?.segmentedTokens?.slices.count, 64)
                XCTAssertEqual(engine.expansion.allocated, 5_000_000)
            } else {
                XCTAssertThrowsError(try engine.installMacroReplacement(body, arguments: [argument])) {
                    XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
                }
                XCTAssertEqual(engine.expansion.allocated, 5_000_000 + 65 * 16)
            }
        }
    }

    func testFrameReturnActionsDepthAndExecutionLimitsRemainActive() throws {
        let engine = job(), argument = Array(repeating: character("A"), count: 32), body = parameter(1) + parameter(1)
        try engine.installMacroReplacement(body, arguments: [argument])
        let old = try XCTUnwrap(engine.frames.last)
        old.cursor = old.tokenCount; old.endsOptionBody = true
        try engine.installMacroReplacement(body, arguments: [argument])
        XCTAssertEqual(engine.frames.count, 2)
        XCTAssertTrue(engine.frames.first === old)
        engine.frames = (0..<512).map { _ in TeXFrame([character("X")]) }
        XCTAssertThrowsError(try engine.installMacroReplacement(body, arguments: [argument])) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        engine.frames = []
        try engine.installMacroReplacement(body, arguments: [argument])
        engine.steps = EngineJob.baseStepLimit - 1
        XCTAssertThrowsError(try engine.raw()) { XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded")) }
    }

    func testFrameMutationDropsSlicesAndArgumentProofs() throws {
        let engine = job()
        engine.frames = [TeXFrame(braces(Array(repeating: character("A"), count: 32)))]
        try engine.macroCall(TeXMacro(prefix: [], delimiters: [[]], body: braces(parameter(1) + parameter(1)), optionalFirst: nil))
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        XCTAssertFalse(frame.balancedArguments.isEmpty)
        frame.tokens = [engine.controlToken("relax")]; frame.cursor = 0
        XCTAssertNil(frame.segmentedTokens)
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertTrue(frame.balancedArguments.isEmpty)
        XCTAssertEqual(frame.tokenCount, 1)
        XCTAssertEqual(try engine.raw()?.symbol, .control("relax"))
    }

    func testDelimitedReaderMatchesAcrossSegmentBoundaries() throws {
        let engine = job(), flat = job()
        let delimiter = "ABABA".unicodeScalars.map { character($0) }
        let body = parameter(1) + Array(delimiter.prefix(2)) + parameter(2)
        let first = Array(repeating: character("X"), count: 32)
        let second = Array(delimiter.dropFirst(2)) + Array(repeating: character("Y"), count: 16)
        try engine.installMacroReplacement(body, arguments: [first, second])
        try flat.push(flat.replacingParameters(in: body, arguments: [first, second]))
        same(try engine.delimitedArgument(delimiter, allowParagraph: true), try flat.delimitedArgument(delimiter, allowParagraph: true))
        while let token = try flat.raw() { same(try XCTUnwrap(engine.raw()), token) }
        XCTAssertNil(try engine.raw())
        XCTAssertEqual(engine.steps, flat.steps)
    }

    func testUnexpandedLookaheadCanCrossSeveralSegments() throws {
        let engine = job(), target = job().controlToken("Stored")
        engine.state.definitions[target.symbol] = .macro(TeXMacro(prefix: [], delimiters: [], body: [character("X")], optionalFirst: nil))
        let body = [engine.controlToken("expandafter")] + parameter(1) + parameter(2) + Array(repeating: character("Z"), count: 40)
        try engine.installMacroReplacement(body, arguments: [[character("{", category: 1), target], [character("}", category: 2)]])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNotNil(frame.segmentedTokens)
        var result: [TeXToken] = []
        XCTAssertTrue(try engine.transferUnexpandedMacroBody(to: &result))
        same(result, [character("X")])
        XCTAssertEqual(frame.cursor, 4)
        XCTAssertEqual(engine.steps, 4)
        XCTAssertEqual(engine.expansion.allocated, 2)
    }

    func testDeadlineStopsBeforeConstructingASegmentedFrame() throws {
        let engine = job()
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try engine.installMacroReplacement(parameter(1) + parameter(1), arguments: [Array(repeating: character("A"), count: 32)])
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertTrue(engine.frames.isEmpty)
        XCTAssertEqual(engine.expansion.allocated, 0)
    }

    func testCancellationStopsBeforeConstructingASegmentedFrame() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let marker = TeXToken(symbol: .character("#", 6), point: engine.point)
            let number = TeXToken(symbol: .character("1", 12), point: engine.point)
            engine.cancellationCheckAt = Int.max
            withUnsafeCurrentTask { $0?.cancel() }
            defer { XCTAssertTrue(engine.frames.isEmpty) }
            try engine.installMacroReplacement([marker, number, marker, number], arguments: [Array(repeating: engine.controlToken("relax"), count: 32)])
        }
        do { _ = try await task.value; XCTFail("Cancelled segmented replacement completed") } catch is CancellationError { }
    }

    func testFrozenOriginalTracesAndExplicitRejections() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/macro-segments")
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                if cases[name]?["exit"] as? Int == 0 {
                    let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                    XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("SEGMENT:") }, cases[name]?["trace"] as? [String], name)
                } else {
                    let reason = name.contains("paragraph") ? "Paragraph ended before a non-long macro argument was complete" : "Forbidden outer control sequence while scanning"
                    XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""], engineProfile: profile), name) {
                        XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                    }
                }
            }
        }
    }
}
