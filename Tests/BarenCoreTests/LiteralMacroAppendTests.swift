import Foundation
import XCTest
@testable import BarenCore

final class LiteralMacroAppendTests: XCTestCase {
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/literal-macro-append")
    }
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    func testOriginalTracesAndDefinitionSemantics() throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in reference.cases.keys.sorted() where reference.cases[name]?.exit == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                    engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("APPEND:") },
                               reference.cases[name]?.trace, name)
            }
        }
    }

    func testInvalidTailParameterStillReportsDefinitionError() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("11-rejected-tail-parameter.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) {
            XCTAssertTrue(String(describing: $0).contains("Undefined parameter in macro definition"))
        }
    }

    private func pattern(_ engine: EngineJob, tail: [TeXToken]) -> TeXFrame {
        let prefix = ["def", "expandafter", "Target", "expandafter"].map(engine.controlToken)
        let opening = TeXToken(symbol: .character("{", 1), point: engine.point)
        let closing = TeXToken(symbol: .character("}", 2), point: engine.point)
        return TeXFrame(prefix + [opening, engine.controlToken("Target")] + tail + [closing])
    }

    private func setBody(_ body: [TeXToken], in engine: EngineJob) {
        engine.state.definitions[.control("Target")] = .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil))
    }

    func testCopiesOldTokensWithoutExpandingOrChangingSourceProvenance() throws {
        let engine = job()
        let point = SourcePoint(file: "original.tex", line: 23, column: 9)
        let stored = TeXToken(symbol: .control("UndefinedUntilUsed"), point: point)
        setBody([stored], in: engine)
        let tail = TeXToken(symbol: .active("!"), point: SourcePoint(file: "tail.tex", line: 8, column: 4))
        engine.frames = [pattern(engine, tail: [tail])]
        XCTAssertTrue(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter")))
        guard case .macro(let result)? = engine.state.definitions[.control("Target")] else { return XCTFail("Missing definition") }
        XCTAssertEqual(result.body.map(\.symbol), [stored.symbol, tail.symbol])
        XCTAssertEqual(result.body.map(\.point), [point, tail.point])
        XCTAssertFalse(result.isLong)
        XCTAssertFalse(result.isProtected)
        XCTAssertFalse(result.isOuter)
        XCTAssertTrue(result.literalAppendBodyIsSafe)
    }

    func testCombinedGroupLimitRejectsAtTheTailTokenAndKeepsOldDefinition() throws {
        let engine = job()
        let token = engine.controlToken("relax")
        setBody(Array(repeating: token, count: 249_999), in: engine)
        let tailPoint = SourcePoint(file: "tail.tex", line: 7, column: 5)
        let tail = TeXToken(symbol: .character("B", 11), point: tailPoint)
        engine.frames = [pattern(engine, tail: [tail])]
        XCTAssertThrowsError(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter"))) {
            let diagnostic = $0 as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "TeX group is too large")
            XCTAssertEqual(diagnostic?.point, tailPoint)
        }
        guard case .macro(let original)? = engine.state.definitions[.control("Target")] else { return XCTFail("Missing original") }
        XCTAssertEqual(original.body.count, 249_999)
    }

    func testUnsafeBodiesAndReplacedPrimitivesDoNotConsumeLookahead() throws {
        for scenario in ["parameter", "unbalanced", "primitive", "frame", "running-head", "layer", "assignment"] {
            let engine = job()
            var body = [engine.controlToken("relax")]
            if scenario == "parameter" { body = [TeXToken(symbol: .character("#", 6), point: engine.point)] }
            if scenario == "unbalanced" { body = [TeXToken(symbol: .character("}", 2), point: engine.point)] }
            setBody(body, in: engine)
            if scenario == "primitive" { engine.state.definitions[.control("def")] = .alias(.control("gdef")) }
            if scenario == "running-head" { engine.isPackingRunningHead = true }
            if scenario == "layer" { engine.isPackingStandardOutputLayer = true }
            if scenario == "assignment" { engine.afterAssignmentToken = engine.controlToken("relax") }
            let frame = pattern(engine, tail: [])
            engine.frames = scenario == "frame" ? Array(repeating: frame, count: 506) : [frame]
            XCTAssertFalse(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter")), scenario)
            XCTAssertEqual(frame.cursor, 0, scenario)
        }
    }

    func testAppendKeepsInputForTheOrdinaryPathNearTheFrameLimit() throws {
        for count in [505, 506] {
            let engine = job()
            setBody([engine.controlToken("relax")], in: engine)
            let frame = pattern(engine, tail: [])
            let filler = TeXFrame([engine.controlToken("relax")])
            engine.frames = Array(repeating: filler, count: count - 1) + [frame]
            XCTAssertEqual(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter")), count == 505)
            XCTAssertEqual(frame.cursor, count == 505 ? frame.tokenCount : 0)
        }
    }

    func testCachedClassificationIsInvalidatedByBodyMutation() throws {
        let engine = job()
        setBody([engine.controlToken("relax")], in: engine)
        engine.frames = [pattern(engine, tail: [])]
        XCTAssertTrue(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter")))
        guard case .macro(var macro)? = engine.state.definitions[.control("Target")] else { return XCTFail("Missing definition") }
        XCTAssertTrue(macro.literalAppendBodyIsSafe)
        try macro.editBody(in: engine) { $0.append(TeXToken(symbol: .character("#", 6), point: engine.point)) }
        XCTAssertFalse(macro.literalAppendBodyIsSafe)
        engine.state.definitions[.control("Target")] = .macro(macro)
        engine.frames = [pattern(engine, tail: [])]
        XCTAssertFalse(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter")))
    }

    func testLongAppendChainDoesNotRedispatchEveryStoredToken() throws {
        let prefix = String(repeating: "X", count: 8_000)
        let source = "\\def\\Target{" + prefix + "}\\def\\Append#1{\\expandafter\\def\\expandafter\\Target\\expandafter{\\Target#1}}" +
            String(repeating: "\\Append{Y}", count: 100) + "\\message{APPEND:completed}Visible.\\bye"
        let engine = EngineJob(project: .memory(["main.tex": .text(source)]))
        _ = try engine.run("main.tex")
        XCTAssertTrue(engine.messages.contains("APPEND:completed"))
        XCTAssertLessThan(engine.steps, 30_000)
        guard case .macro(let result)? = engine.state.definitions[.control("Target")] else { return XCTFail("Missing definition") }
        XCTAssertEqual(result.body.count, 8_100)
    }

    func testExecutionLimitIsCheckedBeforeConsumingThePattern() throws {
        let engine = job()
        setBody([engine.controlToken("relax")], in: engine)
        let frame = pattern(engine, tail: [])
        engine.frames = [frame]
        engine.steps = EngineJob.baseStepLimit - 6
        XCTAssertThrowsError(try engine.executeLiteralMacroAppend(engine.controlToken("expandafter"))) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(frame.cursor, 0)
    }

    func testDeadlineIsCheckedBeforeCopyingTheBody() throws {
        let engine = job()
        setBody([engine.controlToken("relax")], in: engine)
        let frame = pattern(engine, tail: [])
        engine.frames = [frame]
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            _ = try engine.executeLiteralMacroAppend(engine.controlToken("expandafter"))
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(frame.cursor, 0)
    }

    func testCancellationIsCheckedBeforeConsumingThePattern() async throws {
        let ready = AsyncStream<Void>.makeStream(), resume = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            engine.state.definitions[.control("Target")] = .macro(TeXMacro(
                prefix: [], delimiters: [], body: [engine.controlToken("relax")], optionalFirst: nil))
            let frame = TeXFrame([engine.controlToken("def"), engine.controlToken("expandafter"),
                engine.controlToken("Target"), engine.controlToken("expandafter"),
                TeXToken(symbol: .character("{", 1), point: engine.point), engine.controlToken("Target"),
                TeXToken(symbol: .character("}", 2), point: engine.point)])
            engine.frames = [frame]
            engine.cancellationCheckAt = Int.max
            ready.continuation.yield(()); ready.continuation.finish(); resume.wait()
            defer { XCTAssertEqual(frame.cursor, 0) }
            _ = try engine.executeLiteralMacroAppend(engine.controlToken("expandafter"))
        }
        for await _ in ready.stream { break }
        task.cancel(); resume.signal()
        do { _ = try await task.value; XCTFail("Cancelled append completed") } catch is CancellationError { }
    }
}
