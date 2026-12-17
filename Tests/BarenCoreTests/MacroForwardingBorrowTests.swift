import Foundation
import XCTest
@testable import BarenCore

final class MacroForwardingBorrowTests: XCTestCase {
    private func emptyJob() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }

    private func parameter(_ index: Int, job: EngineJob) -> [TeXToken] {
        [TeXToken(symbol: .character("#", 6), point: job.point),
         TeXToken(symbol: .character(Unicode.Scalar(48 + index)!, 12), point: job.point)]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/macro-forwarding")
    }

    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    func testFrozenOriginalSemanticsAndPhysicalInputs() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in expected.cases.keys.sorted() where expected.cases[name]?.exit == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                    engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("FORWARD:") },
                               expected.cases[name]?.trace, name)
            }
        }
    }

    func testRejectedArgumentsAreScannedBeforeBorrowing() throws {
        for (name, reason) in [
            ("12-rejected-nonlong-paragraph.tex", "Paragraph ended"),
            ("13-rejected-outer-even-if-unused.tex", "Forbidden outer control sequence"),
            ("14-rejected-prefix-mismatch.tex", "Macro prefix does not match")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }

    func testArgumentSharesStorageAndBothSidesKeepValueSemantics() throws {
        let job = emptyJob()
        let point = SourcePoint(file: "argument.tex", line: 12, column: 7)
        let token = TeXToken(symbol: .active("!"), point: point, protected: true, frozenRelax: true, spelling: .utf8Scalar)
        var arguments = [Array(repeating: token, count: 249_999)]
        job.expansion = .init(allocated: 5_000_000)
        try job.installMacroReplacement(parameter(1, job: job), arguments: arguments)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertEqual(job.expansion.allocated, 5_000_000)
        arguments[0].withUnsafeBufferPointer { original in
            frame.tokens.withUnsafeBufferPointer { shared in XCTAssertEqual(original.baseAddress, shared.baseAddress) }
        }
        XCTAssertEqual(frame.tokens[0].point, point)
        XCTAssertEqual(frame.tokens[0].symbol, token.symbol)
        XCTAssertTrue(frame.tokens[0].protected)
        XCTAssertTrue(frame.tokens[0].frozenRelax)
        XCTAssertEqual(frame.tokens[0].spelling, .utf8Scalar)
        arguments[0][0] = job.controlToken("par")
        XCTAssertEqual(frame.tokens[0].symbol, token.symbol)
        frame.tokens[1] = job.controlToken("relax")
        XCTAssertEqual(arguments[0][1].symbol, token.symbol)
    }

    func testConstantBodySharesStorageAfterConsumingArguments() throws {
        let job = emptyJob()
        var body = Array(repeating: job.controlToken("relax"), count: 249_999)
        let arguments = [[job.controlToken("undefined")]]
        job.expansion = .init(allocated: 5_000_000)
        try job.installMacroReplacement(body, arguments: arguments)
        let frame = try XCTUnwrap(job.frames.last)
        body.withUnsafeBufferPointer { original in
            frame.tokens.withUnsafeBufferPointer { shared in XCTAssertEqual(original.baseAddress, shared.baseAddress) }
        }
        XCTAssertEqual(job.expansion.allocated, 5_000_000)
        body[0] = job.controlToken("par")
        XCTAssertEqual(frame.tokens[0].symbol, .control("relax"))
    }

    func testOrdinaryMacroCallUsesSharedReplacement() throws {
        let job = emptyJob()
        let macro = TeXMacro(prefix: [], delimiters: [[]], body: parameter(1, job: job), optionalFirst: nil)
        job.frames = [TeXFrame([job.controlToken("relax")])]
        job.expansion = .init(allocated: 5_000_000)
        try job.macroCall(macro)
        XCTAssertEqual(job.expansion.allocated, 5_000_000)
        XCTAssertEqual(try job.raw()?.symbol, .control("relax"))
    }

    func testEmptyArgumentDoesNotAddAnInputFrame() throws {
        let job = emptyJob()
        let frame = TeXFrame([job.controlToken("relax")])
        job.frames = [frame]
        try job.installMacroReplacement(parameter(1, job: job), arguments: [[]])
        XCTAssertEqual(job.frames.count, 1)
        XCTAssertTrue(job.frames[0] === frame)
        XCTAssertEqual(job.expansion.allocated, 0)
    }

    func testSharedReplacementRetainsFrameAndExecutionLimits() throws {
        let job = emptyJob()
        let argument = [job.controlToken("relax")]
        job.frames = (0..<512).map { _ in TeXFrame(argument) }
        XCTAssertThrowsError(try job.installMacroReplacement(parameter(1, job: job), arguments: [argument])) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        job.frames = []
        try job.installMacroReplacement(parameter(1, job: job), arguments: [argument])
        job.steps = EngineJob.baseStepLimit - 1
        XCTAssertThrowsError(try job.raw()) { error in
            XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
        }
    }

    func testOversizedArgumentDoesNotBypassInvocationLimit() throws {
        let job = emptyJob()
        XCTAssertThrowsError(try job.installMacroReplacement(parameter(1, job: job),
            arguments: [Array(repeating: job.controlToken("relax"), count: 250_001)])) { error in
            XCTAssertTrue(String(describing: error).contains("Macro invocation is too large"))
        }
    }

    func testParameterPairsStillDecodeAndConsumeBudget() throws {
        let job = emptyJob()
        let marker = TeXToken(symbol: .character("#", 6), point: job.point)
        job.expansion = .init(allocated: 5_000_000)
        XCTAssertThrowsError(try job.installMacroReplacement([marker, marker], arguments: [[job.controlToken("relax")]])) { error in
            XCTAssertTrue(String(describing: error).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.expansion.allocated, 5_000_001)
    }

    func testInvalidParameterStillReportsItsOriginalDiagnostic() throws {
        let job = emptyJob()
        XCTAssertThrowsError(try job.installMacroReplacement(parameter(2, job: job), arguments: [[job.controlToken("relax")]])) { error in
            XCTAssertTrue(String(describing: error).contains("Invalid parameter in macro body"))
        }
    }

    func testDeadlineCheckedBeforeSharedReplacementInstallation() throws {
        let job = emptyJob()
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try job.installMacroReplacement(parameter(1, job: job), arguments: [[job.controlToken("relax")]])
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertTrue(job.frames.isEmpty)
    }

    func testCancellationCheckedWithoutWaitingForRawCheckpoint() async throws {
        let ready = AsyncStream<Void>.makeStream()
        let resume = DispatchSemaphore(value: 0)
        let task = Task.detached {
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            let body = [TeXToken(symbol: .character("#", 6), point: job.point),
                        TeXToken(symbol: .character("1", 12), point: job.point)]
            job.cancellationCheckAt = Int.max
            ready.continuation.yield(())
            ready.continuation.finish()
            resume.wait()
            try job.installMacroReplacement(body, arguments: [[job.controlToken("relax")]])
        }
        for await _ in ready.stream { break }
        task.cancel()
        resume.signal()
        do { _ = try await task.value; XCTFail("Cancelled shared replacement completed") }
        catch is CancellationError { }
    }
}
