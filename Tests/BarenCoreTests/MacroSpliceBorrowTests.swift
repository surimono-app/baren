import Foundation
import XCTest
@testable import BarenCore

final class MacroSpliceBorrowTests: XCTestCase {
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private func character(_ value: Unicode.Scalar, category: Int = 11, file: String = "body.tex", column: Int = 1) -> TeXToken {
        TeXToken(symbol: .character(value, category), point: SourcePoint(file: file, line: 7, column: column))
    }
    private var parameter: [TeXToken] { [character("#", category: 6), character("1", category: 12)] }
    private func sameToken(_ actual: TeXToken, _ expected: TeXToken, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.symbol, expected.symbol, file: file, line: line)
        XCTAssertEqual(actual.point, expected.point, file: file, line: line)
        XCTAssertEqual(actual.protected, expected.protected, file: file, line: line)
        XCTAssertEqual(actual.frozenRelax, expected.frozenRelax, file: file, line: line)
        XCTAssertEqual(actual.spelling, expected.spelling, file: file, line: line)
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/macro-splice")
    }
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    func testFrozenOriginalTraces() throws {
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in reference.cases.keys.sorted() where reference.cases[name]?.exit == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("SPLICE:") }, reference.cases[name]?.trace, name)
            }
        }
    }
    func testRejectedArgumentsAreStillScannedFirst() throws {
        for (name, reason) in [("13-rejected-nonlong-paragraph.tex", "Paragraph ended"),
                               ("14-rejected-unused-outer-argument.tex", "Forbidden outer control sequence"),
                               ("15-rejected-prefix-mismatch.tex", "Macro prefix does not match")] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }
    func testThreeSlicesShareOriginalBuffersAndKeepValueSemantics() throws {
        let engine = job()
        let unusual = TeXToken(symbol: .active("!"), point: SourcePoint(file: "argument.tex", line: 9, column: 3),
                               protected: true, frozenRelax: true, spelling: .utf8Scalar)
        var body = [character("A")] + parameter + [character("Z", column: 4)]
        var arguments = [[unusual, character("B", file: "argument.tex")]]
        engine.expansion = .init(allocated: 5_000_000)
        try engine.installMacroReplacement(body, arguments: arguments)
        let frame = try XCTUnwrap(engine.frames.last)
        var shared = try XCTUnwrap(frame.borrowedTokens)
        XCTAssertTrue(frame.tokens.isEmpty, "A borrowed frame must not hide a flattened token array")
        XCTAssertEqual(engine.expansion.allocated, 5_000_000)
        XCTAssertEqual(engine.frames.count, 1)
        body.withUnsafeBufferPointer { original in
            shared.prefix.withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
            shared.suffix.withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress! + 3) }
        }
        arguments[0].withUnsafeBufferPointer { original in
            shared.argument.withUnsafeBufferPointer { XCTAssertEqual($0.baseAddress, original.baseAddress) }
        }
        sameToken(frame.token(at: 1), unusual)
        body[0] = engine.controlToken("relax")
        arguments[0][0] = engine.controlToken("par")
        sameToken(frame.token(at: 0), character("A"))
        sameToken(frame.token(at: 1), unusual)
        shared.argument[shared.argument.startIndex] = engine.controlToken("relax")
        sameToken(frame.token(at: 1), unusual)
        XCTAssertEqual(arguments[0][0].symbol, .control("par"))
    }
    func testSeekingAcrossAnEmptyOrLongerArgumentKeepsEverySourcePoint() throws {
        let prefix = [character("A"), character("B", column: 2)]
        let suffix = [character("Z", column: 5), character("Y", column: 6)]
        for (head, tail) in [(prefix, suffix), ([], suffix), (prefix, []), ([], [])] {
            let body = head + parameter + tail
            for length in [0, 1, 2, 3, 67] {
                let argument = (0..<length).map { character("X", file: "call.tex", column: $0 + 1) }
                let expected = try job().replacingParameters(in: body, arguments: [argument])
                let frame = TeXFrame(TeXTokenSplice(body: body, marker: head.count, argument: argument))
                XCTAssertNotNil(frame.borrowedTokens)
                XCTAssertTrue(frame.tokens.isEmpty)
                XCTAssertEqual(frame.tokenCount, expected.count)
                for index in expected.indices.reversed() {
                    sameToken(frame.token(at: index), expected[index])
                    frame.cursor = index
                    var run: [TeXToken] = []
                    let last = frame.appendGroupSlice(until: expected.count, to: &run)
                    XCTAssertEqual(last, expected[frame.cursor - 1].point)
                    XCTAssertEqual(run.count, frame.cursor - index)
                    for (offset, token) in run.enumerated() { sameToken(token, expected[index + offset]) }
                }
            }
        }
    }
    func testRawReadsKeepOneFrameExactTokensAndStepCount() throws {
        for prefix in [[], [character("P")]] {
            for suffix in [[], [character("S", column: 5)]] {
                for argument in [[], [character("A", file: "argument.tex"), character("B", file: "argument.tex")]] {
                    let borrowed = job(), flat = job()
                    let body = prefix + parameter + suffix
                    let expected = try flat.replacingParameters(in: body, arguments: [argument])
                    try flat.push(expected)
                    try borrowed.installMacroReplacement(body, arguments: [argument])
                    XCTAssertEqual(borrowed.frames.count, flat.frames.count)
                    while let token = try flat.raw() {
                        sameToken(try XCTUnwrap(borrowed.raw()), token)
                    }
                    XCTAssertNil(try borrowed.raw())
                    XCTAssertEqual(borrowed.steps, flat.steps)
                    XCTAssertTrue(borrowed.frames.isEmpty)
                }
            }
        }
    }
    func testLiteralRunsCrossSlicesWithoutFlatteningAndRespectSourceBoundaries() throws {
        let engine = job()
        let body = [character("A")] + parameter + [character("D", column: 4)]
        let argument = [character("B", column: 2), character("C", column: 3)]
        try engine.installMacroReplacement(body, arguments: [argument])
        let frame = try XCTUnwrap(engine.frames.last)
        frame.cursor = 1
        var text = "A"
        let result = frame.appendLiteralRun(to: &text, after: body[0].point, categories: TeXCategories(), limit: 100)
        XCTAssertEqual(text, "ABCD")
        XCTAssertEqual(result?.count, 3)
        XCTAssertEqual(result?.last, body.last?.point)
        XCTAssertTrue(frame.canFinishBeforeExpansion)
        XCTAssertTrue(frame.tokens.isEmpty)
        let second = TeXFrame(TeXTokenSplice(body: body, marker: 1, argument: [character("X", file: "other.tex")]))
        var stopped = ""
        XCTAssertEqual(second.appendLiteralRun(to: &stopped, after: body[0].point, categories: TeXCategories(), limit: 100)?.count, 1)
        XCTAssertEqual(stopped, "A")
        XCTAssertEqual(second.cursor, 1)
    }
    func testSuspendedScannersRestoreTheSameBorrowedFrameAndCursor() throws {
        let engine = job()
        try engine.installMacroReplacement([character("A")] + parameter + [character("Z")], arguments: [[character("B")]])
        let frame = try XCTUnwrap(engine.frames.last)
        _ = try engine.raw()
        let oldPoint = engine.point
        let value = try engine.scanArgument([engine.controlToken("relax")]) { 42 }
        XCTAssertEqual(value, 42)
        XCTAssertTrue(engine.frames.last === frame)
        XCTAssertEqual(frame.cursor, 1)
        XCTAssertEqual(engine.point, oldPoint)
        sameToken(try XCTUnwrap(engine.raw()), character("B"))
        XCTAssertTrue(frame.tokens.isEmpty)
    }
    func testUnexpandedMacroPeekCrossesAllThreeSlices() throws {
        let engine = job()
        let target = engine.controlToken("SpliceStored")
        engine.state.definitions[target.symbol] = .macro(TeXMacro(prefix: [], delimiters: [], body: [character("X")], optionalFirst: nil))
        let body = [engine.controlToken("expandafter")] + parameter + [character("}", category: 2)]
        try engine.installMacroReplacement(body, arguments: [[character("{", category: 1), target]])
        var result: [TeXToken] = []
        XCTAssertTrue(try engine.transferUnexpandedMacroBody(to: &result))
        XCTAssertEqual(result.map(\.symbol), [character("X").symbol])
        XCTAssertEqual(engine.frames.last?.cursor, 4)
        XCTAssertEqual(engine.steps, 4)
        XCTAssertEqual(engine.expansion.allocated, 2, "The existing unexpanded transfer charge remains independent")
        XCTAssertTrue(try XCTUnwrap(engine.frames.last).tokens.isEmpty)
    }
    func testFrameReuseExplicitlyDropsBorrowedStorage() throws {
        let engine = job()
        try engine.installMacroReplacement([character("A")] + parameter, arguments: [[character("B")]])
        let frame = try XCTUnwrap(engine.frames.last)
        frame.tokens = [engine.controlToken("relax")]
        frame.cursor = 0
        XCTAssertNil(frame.borrowedTokens)
        XCTAssertEqual(frame.tokenCount, 1)
        XCTAssertEqual(frame.token(at: 0).symbol, .control("relax"))
    }
    func testFrameExecutionAndInvocationLimitsRemainActive() throws {
        let engine = job(), body = [character("A")] + parameter + [character("Z")]
        engine.frames = (0..<512).map { _ in TeXFrame([character("X")]) }
        XCTAssertThrowsError(try engine.installMacroReplacement(body, arguments: [[character("B")]])) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        engine.frames = []
        XCTAssertThrowsError(try engine.installMacroReplacement(body, arguments: [Array(repeating: character("B"), count: 250_000)])) {
            XCTAssertTrue(String(describing: $0).contains("Macro invocation is too large"))
        }
        try engine.installMacroReplacement(body, arguments: [Array(repeating: character("B"), count: 249_999)])
        XCTAssertEqual(engine.frames.last?.tokenCount, 250_001, "The old insertion bound does not include following literals")
        engine.steps = EngineJob.baseStepLimit - 1
        XCTAssertThrowsError(try engine.raw()) { XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded")) }
    }
    func testRepeatedAndEscapedParametersKeepMaterializedBudget() throws {
        let engine = job()
        engine.expansion = .init(allocated: 5_000_000)
        XCTAssertThrowsError(try engine.installMacroReplacement(parameter + parameter, arguments: [[character("A")]])) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(engine.expansion.allocated, 5_000_002)
        let invalid = job()
        XCTAssertThrowsError(try invalid.installMacroReplacement([character("A"), character("#", category: 6)], arguments: [])) {
            XCTAssertTrue(String(describing: $0).contains("Trailing parameter marker"))
        }
        XCTAssertThrowsError(try invalid.installMacroReplacement([character("A"), character("#", category: 6), character("9", category: 12)], arguments: [])) {
            XCTAssertTrue(String(describing: $0).contains("Invalid parameter in macro body"))
        }
    }
    func testConsumedFramesRetireButReturnActionsRemain() throws {
        let engine = job(), body = [character("A")] + parameter
        try engine.installMacroReplacement(body, arguments: [[character("B")]])
        let consumed = try XCTUnwrap(engine.frames.last)
        consumed.cursor = consumed.tokenCount
        try engine.installMacroReplacement(body, arguments: [[character("C")]])
        XCTAssertEqual(engine.frames.count, 1)
        XCTAssertFalse(engine.frames.last === consumed)
        let action = try XCTUnwrap(engine.frames.last)
        action.cursor = action.tokenCount
        action.endsOptionBody = true
        try engine.installMacroReplacement(body, arguments: [[character("D")]])
        XCTAssertEqual(engine.frames.count, 2)
        XCTAssertTrue(engine.frames.first === action)
    }
    func testDeadlineCheckedBeforeSpliceInstallation() throws {
        let engine = job()
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try engine.installMacroReplacement([character("A")] + parameter, arguments: [[character("B")]])
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertTrue(engine.frames.isEmpty)
    }
    func testCancellationCheckedBeforeSpliceInstallation() async throws {
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let body = [engine.controlToken("relax"), TeXToken(symbol: .character("#", 6), point: engine.point),
                        TeXToken(symbol: .character("1", 12), point: engine.point)]
            engine.cancellationCheckAt = Int.max
            withUnsafeCurrentTask { $0?.cancel() }
            defer { XCTAssertTrue(engine.frames.isEmpty) }
            try engine.installMacroReplacement(body, arguments: [[engine.controlToken("relax")]])
        }
        do { _ = try await task.value; XCTFail("Cancelled splice completed") } catch is CancellationError { }
    }
}
