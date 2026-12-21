import XCTest
@testable import BarenCore

final class InputReaderTests: XCTestCase {
    func testAllListBackingsReturnToTheCallerAndForgetReplacedTokens() throws {
        let job = EngineJob(project: .memory([:]))
        let values = ["start", "body", "end"].map { job.controlToken($0) }
        let first = values[0..<1], middle = values[1..<2], last = values[2..<3]
        let replacement = [values[0], job.controlToken("slot"), job.controlToken("number"), values[2]]
        let splice = TeXTokenSplice(body: replacement, marker: 1, argument: [values[1]])
        for frame in [TeXFrame(values), TeXFrame(splice), TeXFrame(TeXTokenSegments([first, middle, last]))] {
            let caller = TeXFrame([job.controlToken("return")])
            job.frames = [caller, frame]
            for (i, token) in values.enumerated() {
                XCTAssertTrue(frame.hasReadyToken)
                XCTAssertFalse(frame.canFinishBeforeExpansion)
                XCTAssertEqual(try job.raw()?.symbol, token.symbol)
                XCTAssertEqual(frame.cursor, i + 1)
            }
            XCTAssertTrue(frame.canFinishBeforeExpansion)
            XCTAssertFalse(frame.hasReadyToken)
            XCTAssertEqual(try job.raw()?.symbol, .control("return"))
            XCTAssertTrue(job.frames.last === caller)
            frame.cursor = 0
            frame.tokens = [job.controlToken("replacement")]
            frame.endsOptionBody = true
            job.frames = [frame]
            XCTAssertEqual(try job.raw()?.symbol, .control("replacement"))
            XCTAssertFalse(frame.canFinishBeforeExpansion)
            XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
            XCTAssertNil(try job.raw())
        }
    }

    func testReturnIntoRestrictedScanStillRejectsAnAlignmentEnd() throws {
        let job = EngineJob(project: .memory([:]))
        var end = job.controlToken("endtemplate")
        end.alignmentEnd = true
        job.frames = [TeXFrame([end]), TeXFrame([])]
        job.restrictedScanDepth = 1
        XCTAssertThrowsError(try job.raw()) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "Forbidden alignment template end while scanning")
        }
    }

    func testBoundedReadersReturnDirectlyToNonliteralTokens() throws {
        for distance in [1, 2, 3, 1024] {
            for scan in ["group", "name", "replacement"] {
                let job = EngineJob(project: .memory(["a.tex": .text("")]))
                let position = SourcePoint(file: "caller.tex", line: 3, column: 27)
                let symbol: TeXSymbol = scan == "name" ? .control("endcsname") : .character("}", 2)
                let end = TeXToken(symbol: symbol, point: position)
                let caller = TeXFrame([end, job.controlToken("after")])
                job.frames = [caller, TeXFrame([])]
                job.cancellationCheckAt = distance
                switch scan {
                case "name": XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(""))
                case "group": XCTAssertTrue(try job.groupBody().isEmpty)
                default: XCTAssertTrue(try job.expandedListBody(use: .macroReplacement, balanced: true).isEmpty)
                }
                XCTAssertEqual(job.steps, 1)
                XCTAssertEqual(job.execution.untilPoll, distance + (distance <= 2 ? 1024 : 0) - 2)
                XCTAssertTrue(job.frames.last === caller)
                XCTAssertEqual(job.point, position)
                XCTAssertEqual(caller.cursor, 1)
                XCTAssertEqual(try job.raw()?.symbol, .control("after"))
            }
        }
    }

    func testReturnToLiteralOrSubstitutionExposesItsIndexFirst() throws {
        let job = EngineJob(project: .memory(["a.tex": .text("")]))
        let tokens = Array(repeating: job.controlToken("relax"), count: 9)
        let caller = TeXFrame(tokens)
        caller.retainBalancedArgument(tokens, index: 1, offset: 0, balanced: 1, paragraphFree: 1)
        job.frames = [caller, TeXFrame([])]
        try job.returnEmptyTokenFrames(for: .group)
        XCTAssertTrue(job.frames.last === caller)
        XCTAssertEqual(caller.cursor, 0)
        let plain = TeXFrame([TeXToken(symbol: .character("x", 11), point: job.point)])
        job.frames = [plain, TeXFrame([])]
        try job.returnEmptyTokenFrames(for: .literal)
        XCTAssertTrue(job.frames.last === plain)
        XCTAssertEqual(plain.cursor, 0)
    }

    func testReadyListAndReturnChargeBeforeAdvancingTheNextCursor() throws {
        for remaining in 1...4 {
            let job = EngineJob(project: .memory([:]))
            let caller = TeXFrame([job.controlToken("caller")])
            let body = TeXFrame(["first", "second"].map { job.controlToken($0) })
            job.frames = [caller, body]
            job.steps = EngineJob.baseStepLimit - remaining
            job.cancellationCheckAt = Int.max
            for name in ["first", "second"].prefix(remaining - 1) {
                XCTAssertEqual(try job.raw()?.symbol, .control(name))
            }
            XCTAssertThrowsError(try job.raw()) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(body.cursor, min(remaining - 1, 2))
            XCTAssertEqual(caller.cursor, 0)
            XCTAssertEqual(job.frames.count, remaining == 4 ? 1 : 2)
            XCTAssertEqual(job.steps, EngineJob.baseStepLimit)
        }
    }

    func testLastFusibleReturnPreservesTheRemainingStep() throws {
        let job = EngineJob(project: .memory([:]))
        let caller = TeXFrame(["first", "second", "unread"].map { job.controlToken($0) })
        job.frames = [caller, TeXFrame([])]
        job.steps = EngineJob.baseStepLimit - 3
        job.cancellationCheckAt = Int.max
        // One spare step after the pop permits the combined read. It
        // remains available for the next token on successful return.
        XCTAssertEqual(try job.raw()?.symbol, .control("first"))
        XCTAssertEqual(job.steps, EngineJob.baseStepLimit - 2)
        XCTAssertEqual(try job.raw()?.symbol, .control("second"))
        XCTAssertThrowsError(try job.raw()) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(caller.cursor, 2)
        XCTAssertEqual(job.steps, EngineJob.baseStepLimit)
    }

    func testCancellationAtReturnLeavesCallerTokenUnread() async throws {
        for poll in 2...4 {
            let interrupted = Task.detached { () throws -> [Int] in
                let job = EngineJob(project: .memory([:]))
                let caller = TeXFrame([job.controlToken("caller"), job.controlToken("next")])
                let body = TeXFrame([job.controlToken("body")])
                job.frames = [caller, body]
                job.cancellationCheckAt = poll
                _ = try job.raw()
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    _ = try job.raw()
                    _ = try job.raw()
                } catch is CancellationError {
                    return [job.frames.count, body.cursor, caller.cursor, job.steps]
                }
                return []
            }
            let result = try await interrupted.value
            // Poll on the pop, the caller's first token, or the following token.
            XCTAssertEqual(result, poll == 2 ? [2, 1, 0, 2] : poll == 3 ? [1, 1, 0, 3] : [1, 1, 1, 3])
        }
    }

    func testReturnPollsBeforeReadingAnotherReadyToken() throws {
        let job = EngineJob(project: .memory([:]))
        let caller = TeXFrame([job.controlToken("caller"), job.controlToken("next")])
        job.frames = [caller, TeXFrame([job.controlToken("body")])]
        job.cancellationCheckAt = 3
        XCTAssertEqual(try job.raw()?.symbol, .control("body"))
        XCTAssertEqual(job.execution.untilPoll, 2)
        XCTAssertEqual(try job.raw()?.symbol, .control("caller"))
        XCTAssertEqual(job.steps, 2)
        XCTAssertEqual(job.execution.untilPoll, ExecutionSteps.pollInterval)
        XCTAssertEqual(try job.raw()?.symbol, .control("next"))
        XCTAssertEqual(job.execution.untilPoll, ExecutionSteps.pollInterval - 1)
    }

    func testMultipleReturnsStillCheckTheLimitBeforeTheCallerToken() throws {
        for remaining in 1...4 {
            let job = EngineJob(project: .memory(["a.tex": .text("")]))
            let caller = TeXFrame([job.controlToken("endcsname")])
            job.frames = [caller, TeXFrame([]), TeXFrame([]), TeXFrame([])]
            job.steps = EngineJob.baseStepLimit - remaining
            job.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try job.scanControlName(deferBranchAt: nil)) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(job.frames.count, 5 - remaining)
            XCTAssertEqual(caller.cursor, 0)
        }
        let job = EngineJob(project: .memory(["a.tex": .text("")]))
        let caller = TeXFrame([job.controlToken("endcsname")])
        job.frames = [caller, TeXFrame([]), TeXFrame([]), TeXFrame([])]
        XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(""))
        XCTAssertEqual(job.steps, 3)
        XCTAssertEqual(caller.cursor, 1)
    }

    func testFullStackRejectsNewInputBeforeChargingOrChangingCategories() throws {
        let job = EngineJob(project: .memory(["a.tex": .text("text")]))
        let at = job.state.categories["@"]
        let token = job.controlToken("relax")
        job.frames = (0..<512).map { _ in TeXFrame([token]) }
        XCTAssertThrowsError(try job.readFile("a.tex", makeAtLetter: true)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "Input stack limit exceeded")
        }
        XCTAssertTrue(job.inputs.isEmpty)
        XCTAssertEqual(job.inputBudget.bytesRead, 0)
        XCTAssertEqual(job.state.categories["@"], at)
        XCTAssertThrowsError(try job.push([token])) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "TeX expansion limit exceeded")
        }
        // A consumed replacement may still make room for a tail call.
        XCTAssertEqual(try job.raw()?.symbol, .control("relax"))
        try job.push([token])
        XCTAssertEqual(job.frames.count, 512)
        job.frames.removeLast()
        try job.readFile("a.tex", makeAtLetter: true)
        XCTAssertEqual(job.frames.count, 512)
        XCTAssertEqual(job.inputs, ["a.tex"])
        XCTAssertEqual(job.inputBudget.bytesRead, 4)
        XCTAssertEqual(job.state.categories["@"], 11)
    }

    func testRegisterShortcutsCheckBothLimitsBeforeScanningArguments() throws {
        let programs = [
            (#"\long\def\go#1\Stop#2\relax#3{\storage{#1}\edef#3{\the\storage}}"#, #"A\Stop B\relax\result"#),
            (#"\long\def\go#1\Stop#2{\storage{#1}\def\result{#2}}"#, #"A\Stop{tail}"#)
        ]
        for (index, program) in programs.enumerated() {
            for (count, depth, eligible) in [(505, 61, true), (506, 61, false), (505, 62, false)] {
                let source = #"\toksdef\storage=231\storage{old}"# + program.0 + #"\bye"#
                let job = EngineJob(project: .memory(["setup.tex": .text(source)]))
                _ = try job.run("setup.tex")
                let token = job.controlToken("go")
                guard case .macro(let macro)? = job.getMeaning(token) else { return XCTFail("Missing go") }
                let filler = TeXFrame([job.controlToken("relax")])
                job.frames = Array(repeating: filler, count: count - 1)
                job.frames.append(TeXFrame(TeXReader(file: "call.tex", text: program.1), restoreAt: nil))
                job.expansionDepth = depth
                let handled = try index == 0 ? job.executeTokenListDefinition(token, macro: macro)
                                             : job.executeTokenRegisterAssignment(token, macro: macro)
                XCTAssertEqual(handled, eligible)
                XCTAssertEqual(job.expansionDepth, depth)
                XCTAssertEqual(job.state.tokenLists[231]?.compactMap(\.symbol.literal).joined(), eligible ? "A" : "old")
                if !handled { XCTAssertEqual(try job.raw()?.symbol.literal, "A") }
            }
        }
    }

    func testNestedExpansionRestoresDepthAtTheLimit() throws {
        let job = EngineJob(project: .memory([:]))
        let token = job.controlToken("relax")
        job.expansionDepth = 63
        XCTAssertTrue(try job.expandList([]).isEmpty)
        XCTAssertFalse(try job.expandOne(token))
        XCTAssertEqual(job.expansionDepth, 63)
        XCTAssertThrowsError(try job.expandList([token])) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "Expansion nesting limit exceeded")
        }
        XCTAssertEqual(job.expansionDepth, 63)
        try job.push([token, token])
        XCTAssertThrowsError(try job.expandOne(job.controlToken("expandafter"))) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.reason, "expandafter nesting limit exceeded")
        }
        XCTAssertEqual(job.expansionDepth, 63)
        XCTAssertNil(try job.raw())
        job.expansionDepth = 64
        XCTAssertThrowsError(try job.expandList([]))
        XCTAssertThrowsError(try job.expandOne(token))
        XCTAssertEqual(job.expansionDepth, 64)
    }

    private func readerJob() throws -> EngineJob {
        let job = EngineJob(project: .memory(["piece.tex": .text("% comment\n")]))
        job.state.tokenLists[EngineJob.everyEOFRegister] = [job.controlToken("relax")]
        try job.readFile("piece.tex", makeAtLetter: true)
        return job
    }

    func testLoaderProbeStopsAfterEOFButBeforeEmittingTheBoundary() throws {
        let job = try readerJob()
        let file = try XCTUnwrap(job.frames.last)
        file.endsLoader = true
        XCTAssertEqual(try job.raw(stopAtLoaderEnd: true)?.symbol, .control("relax"))
        XCTAssertTrue(file.emittedEOF)
        XCTAssertNil(try job.raw(stopAtLoaderEnd: true))
        XCTAssertFalse(file.emittedLoaderBoundary)
        XCTAssertTrue(job.frames.last === file)
        XCTAssertEqual(job.state.categories["@"], 11)
        XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
        XCTAssertTrue(file.emittedLoaderBoundary)
        XCTAssertNil(try job.raw(stopAtLoaderEnd: true))
        XCTAssertTrue(job.frames.last === file)
    }

    func testLoaderCompletesAfterBothBoundariesAndRestoresTheReadingContext() throws {
        let job = try readerJob()
        let file = try XCTUnwrap(job.frames.last)
        let original = try XCTUnwrap(file.restoreAt)
        job.setCurrentInputName("caller.tex")
        job.setTokenMacro("g__filehook_input_file_seq", [job.controlToken("s__seq")])
        try job.beginFileContext("piece.tex")
        let loaded = LaTeXFileOptions(name: "piece", ext: "tex", options: [], minimum: nil)
        job.loader.stack.append(loaded)
        file.endsLoader = true

        XCTAssertEqual(try job.raw()?.symbol, .control("relax"))
        XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
        XCTAssertFalse(loaded.startedEndHook)
        XCTAssertEqual(try job.raw()?.symbol, .control("baren@fileafter"))
        XCTAssertTrue(loaded.startedEndHook)
        XCTAssertFalse(job.frames.last === file)
        XCTAssertEqual(try job.raw()?.symbol, .control("baren@finishloadedfile"))
        XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
        job.afterAssignmentToken = job.controlToken("callback")
        XCTAssertThrowsError(try job.raw()) {
            XCTAssertTrue(($0 as? EngineDiagnostic)?.reason.contains("file completion boundary") == true)
        }
        XCTAssertTrue(job.frames.last === file)
        XCTAssertTrue(job.loader.stack.last === loaded)
        XCTAssertEqual(job.state.categories["@"], 11)
        XCTAssertTrue(job.inputContext.locations(in: []).isEmpty)

        job.afterAssignmentToken = nil
        XCTAssertNil(try job.raw())
        XCTAssertTrue(job.frames.isEmpty)
        XCTAssertTrue(job.loader.stack.isEmpty)
        XCTAssertTrue(job.loader.fileContexts.isEmpty)
        XCTAssertEqual(job.state.categories["@"], original)
        XCTAssertEqual(try job.textValue([job.controlToken("CurrentFile")]), "caller.tex")
        XCTAssertEqual(job.fail("done").inputStack, [SourcePoint(file: "piece.tex", line: 2, column: 1)])
    }

    func testPendingCallbackStopsBeforeTheCallerIsRestored() throws {
        let job = try readerJob()
        let file = try XCTUnwrap(job.frames.last)
        file.requiresInputReturnAssignments = true
        let original = try XCTUnwrap(file.restoreAt)
        job.afterAssignmentToken = job.controlToken("callback")
        XCTAssertEqual(try job.raw()?.symbol, .control("relax"))
        XCTAssertThrowsError(try job.raw()) {
            XCTAssertTrue(($0 as? EngineDiagnostic)?.reason.contains("LaTeX input return") == true)
        }
        XCTAssertTrue(job.frames.last === file)
        XCTAssertEqual(job.state.categories["@"], 11)
        XCTAssertTrue(job.inputContext.locations(in: []).isEmpty)
        job.afterAssignmentToken = nil
        XCTAssertNil(try job.raw())
        XCTAssertTrue(job.frames.isEmpty)
        XCTAssertEqual(job.inputLineNumber, 2)
        XCTAssertEqual(job.state.categories["@"], original)
    }

    func testOptionBoundaryAppearsOnlyOnceAfterTheFinalToken() throws {
        let job = EngineJob(project: .memory([:]))
        let caller = TeXFrame([job.controlToken("caller")])
        let body = TeXFrame([job.controlToken("body")])
        body.endsOptionBody = true
        job.frames = [caller, body]
        XCTAssertEqual(try job.raw()?.symbol, .control("body"))
        try job.returnEmptyTokenFrames()
        XCTAssertTrue(job.frames.last === body)
        XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
        XCTAssertFalse(body.endsOptionBody)
        XCTAssertEqual(try job.raw()?.symbol, .control("caller"))
        XCTAssertNil(try job.raw())
    }
}
