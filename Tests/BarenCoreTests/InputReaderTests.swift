import XCTest
@testable import BarenCore

final class InputReaderTests: XCTestCase {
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
