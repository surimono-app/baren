import XCTest
@testable import BarenCore

final class InputReaderTests: XCTestCase {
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
