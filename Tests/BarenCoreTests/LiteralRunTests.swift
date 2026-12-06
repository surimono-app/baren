import XCTest
@testable import BarenCore

final class LiteralRunTests: XCTestCase {
    private func text(_ source: String) throws -> [(String, SourcePoint)] {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        return result.events.compactMap {
            if case .text(let value, let point) = $0 { return (value, point) }
            return nil
        }
    }

    func testLiteralsPreserveSpacesMacrosAndPhysicalOrigins() throws {
        let runs = try text(#"\def\word{From Macro}%"# + "\n" + #"AA   BB\relax XX % ignored"# +
                            "\n" + #"\word\relax YY^^21\bye"#)
        XCTAssertEqual(runs.map(\.0), ["AA BBXX ", "From Macro", "YY!"])
        XCTAssertEqual(runs.map { $0.1.line }, [2, 1, 3])
    }

    func testDynamicCategoryTableRestoresBothASCIIAndUnicode() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"""
        \catcode9731=13 \def☃{snow}
        {\catcode65=13 \def A{replace}BBA☃!\global\catcode64=11}
        \def\word@name{ok}\typeout{C=\the\catcode65/\the\catcode9731/\the\catcode64}
        \word@name\bye
        """#])
        XCTAssertEqual(result.messages, ["C=11/13/11"])
        let fullText = result.events.compactMap { if case .text(let value, _) = $0 { return value }; return nil }.joined()
        XCTAssertEqual(fullText.split(whereSeparator: \.isWhitespace).joined(), "BBreplacesnow!ok")
    }

    func testCategoryTwelveSpaceAndCharacterConstantStayInTheSameWord() throws {
        let source = #"""
        \documentclass{baren}\setlength{\textwidth}{19pt}
        \begin{document}
        AA BB\par
        {\catcode32=12 AA  BB}\par
        \chardef\slot=32 AA\slot BB\par
        \end{document}
        """#
        let page = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        let runs = page.pages.flatMap(\.runs).filter { $0.role == "body" }
        let lines = Dictionary(grouping: runs, by: \.ySP)
        let texts = lines.keys.sorted().map { lines[$0]!.map(\.text).joined() }
        XCTAssertEqual(texts, ["AA", "BB", "AA  BB", "AA BB"])
        let literal = try XCTUnwrap(runs.first { $0.text == "AA  BB" })
        XCTAssertEqual(literal.glyphOffsetsSP?.count, 6)
    }

    func testStepLimitStopsAtUsualRawTokenAcrossACancellationCheckpoint() throws {
        let line = String(repeating: "A", count: 4096) + #"\bye"#
        let job = EngineJob(project: .memory(["main.tex": .text(line)]))
        job.steps = EngineJob.baseStepLimit - 10
        job.cancellationCheckAt = EngineJob.baseStepLimit - 5
        XCTAssertThrowsError(try job.run("main.tex")) { error in
            guard let diag = error as? EngineDiagnostic else { return XCTFail("Expected a TeX diagnostic") }
            XCTAssertEqual(diag.reason, "TeX execution limit exceeded")
            XCTAssertEqual(diag.point, SourcePoint(file: "main.tex", line: 1, column: 9))
        }
    }

    func testOutputLimitKeepsPhysicalLocationFollowingReducedInput() throws {
        let job = EngineJob(project: .memory(["main.tex": .text(#"^^41ABCD\bye"#)]))
        job.outputBytes = 4_194_301
        XCTAssertThrowsError(try job.run("main.tex")) { error in
            guard let diag = error as? EngineDiagnostic else { return XCTFail("Expected a TeX diagnostic") }
            XCTAssertEqual(diag.reason, "Text output limit exceeded")
            XCTAssertEqual(diag.point, SourcePoint(file: "main.tex", line: 1, column: 7))
        }
    }
}
