import XCTest
@testable import BarenCore

final class TeXInputContextTests: XCTestCase {
    private func frame(_ file: String, line: Int) -> TeXFrame {
        TeXFrame(TeXReader(file: file, text: "X", firstLine: line), restoreAt: nil)
    }

    func testNestedArgumentScansRestoreEachCursorAndPositionAfterAnError() throws {
        let job = EngineJob(project: .memory([:]))
        let main = frame("main.tex", line: 11)
        job.frames = [main]
        job.point = SourcePoint(file: "command.sty", line: 9, column: 3)
        let origin = job.point
        try job.scanArgument([job.controlToken("relax")]) {
            let outer = try XCTUnwrap(job.frames.last)
            XCTAssertEqual(job.inputLineNumber, 11)
            let inside = self.frame("inside.tex", line: 24)
            job.frames.append(inside)
            let argument = SourcePoint(file: "value.tex", line: 15, column: 2)
            job.point = argument
            XCTAssertThrowsError(try job.scanArgument([]) { () -> Void in
                XCTAssertEqual(job.inputLineNumber, 24)
                job.frames.append(self.frame("nested.tex", line: 32))
                XCTAssertEqual(job.inputLineNumber, 32)
                _ = try job.raw()
                throw job.fail("nested")
            }) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.inputStack.map(\.file), ["nested.tex", "inside.tex", "main.tex"])
                XCTAssertEqual(diagnostic?.inputStack.map(\.line), [32, 24, 11])
            }
            XCTAssertEqual(job.point, argument)
            XCTAssertTrue(job.frames.last === inside)
            XCTAssertEqual(job.inputLineNumber, 24)
            job.frames.removeLast()
            XCTAssertTrue(job.frames.last === outer)
            XCTAssertEqual(outer.cursor, 0)
        }
        XCTAssertEqual(job.point, origin)
        XCTAssertEqual(job.inputLineNumber, 11)
        XCTAssertTrue(job.frames.last === main)
        XCTAssertEqual(try job.raw()?.point.line, 11)
    }

    func testExpansionAndArgumentErrorsLeaveTheCallerUnread() throws {
        let job = EngineJob(project: .memory([:]))
        let caller = frame("source.tex", line: 14)
        job.frames = [caller]
        let origin = SourcePoint(file: "caller.sty", line: 7, column: 4)
        let inner = SourcePoint(file: "argument.tex", line: 1, column: 2)
        job.point = origin
        job.restrictedScanDepth = 2
        let unfinished = TeXToken(symbol: .control("the"), point: inner)
        XCTAssertThrowsError(try job.expandList([unfinished], use: .macroReplacement)) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.inputStack.map(\.line), [14])
            XCTAssertEqual((error as? EngineDiagnostic)?.point, inner)
        }
        XCTAssertEqual(job.point, origin)
        XCTAssertEqual(job.expansionDepth, 0)
        XCTAssertEqual(job.restrictedScanDepth, 2)
        XCTAssertEqual(job.inputContext.streamDepth, 0)
        let extra = TeXToken(symbol: .character("Q", 11), point: inner)
        XCTAssertThrowsError(try job.scanArgument([extra]) { () }) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.point, inner)
            XCTAssertTrue(diagnostic?.reason.contains("Unexpected trailing token") == true)
        }
        XCTAssertEqual(job.point, origin)
        XCTAssertEqual(job.inputContext.streamDepth, 0)
        XCTAssertTrue(job.frames.last === caller)
        XCTAssertEqual(try job.raw()?.symbol.literal, "X")
    }

    func testEveryEOFAndExhaustedStackKeepThePhysicalLine() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("% first\n% second\n")]))
        job.state.tokenLists[EngineJob.everyEOFRegister] = [job.controlToken("relax")]
        try job.readFile("main.tex")
        XCTAssertEqual(try job.raw()?.symbol, .control("relax"))
        let last = SourcePoint(file: "main.tex", line: 3, column: 1)
        XCTAssertEqual(job.inputLineNumber, 3)
        XCTAssertEqual(job.fail("eof").inputStack, [last])
        try job.scanArgument([]) {
            XCTAssertEqual(job.inputContext.streamDepth, 1)
            XCTAssertEqual(job.inputLineNumber, 3)
            XCTAssertEqual(job.fail("eof in argument").inputStack, [last])
        }
        XCTAssertNil(try job.raw())
        XCTAssertTrue(job.frames.isEmpty)
        XCTAssertEqual(job.inputLineNumber, 3)
        XCTAssertEqual(job.fail("done").inputStack, [last])
    }
}
