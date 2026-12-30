import XCTest
@testable import BarenCore

final class EndInputTests: XCTestCase {
    private func compile(_ body: String, files: [String: String] = [:]) throws -> PageDocument {
        var project = files
        project["main.tex"] = body + #"\bye"#
        return try Baren.compile(entry: "main.tex", files: project, fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testEndInputBeforeAnotherFileUsesItsFirstRefill() throws {
        // Opening a real file reads its first line. The next refill
        // consumes the pending request without inserting \everyeof.
        for separator in ["\n", "\r\n", "\r"] {
            let doc = try compile(#"""
            \endlinechar=-1 \everyeof{\message{eof}}
            \input outer.tex\relax\message{done}
            \everyeof{}X
            """#, files: [
                "outer.tex": [
                    #"\message{A}\endinput\input inner.tex\relax\message{B}"#,
                    #"\message{C}"#
                ].joined(separator: separator),
                "inner.tex": #"\message{D}"# + separator + #"\message{E}"#
            ])
            XCTAssertEqual(doc.messages, ["A", "D", "B", "C", "eof", "done"])
        }
    }

    func testEndInputFollowsConsecutiveFirstLinesOnlyOnce() throws {
        let doc = try compile(#"""
        \everyeof{\message{eof}}
        \def\stopreading{\endinput}\stopreading\input a.tex\relax\message{back}
        \everyeof{}X
        """#, files: [
            "a.tex": "\\input b.tex\\relax\\message{A}\n\\message{B}",
            "b.tex": "\\message{C}\\input c.tex\\relax\\message{D}\n\\message{E}",
            "c.tex": "\\message{F}\n\\message{G}"
        ])
        XCTAssertEqual(doc.messages, ["C", "F", "D", "E", "eof", "A", "B", "eof", "back"])
    }

    func testEndInputBeforeScantokensStopsAtTheFirstPseudoLine() throws {
        // Unlike a real file, a pseudo-file requests a refill before
        // reading any of its text.
        let doc = try compile(#"""
        \everyeof{\message{eof}}
        \input part.tex\relax\message{back}
        \everyeof{}X
        """#, files: ["part.tex": #"""
        \message{A}\endinput\scantokens{\message{skipped}}\message{B}
        \message{C}
        """#])
        XCTAssertEqual(doc.messages, ["A", "B", "C", "eof", "back"])
    }

    func testEndInputAfterOpeningUnreadScantokensSkipsItsFirstLine() throws {
        let doc = try compile(#"""
        \everyeof{\message{eof}}
        \expandafter\endinput\scantokens{\message{skipped}}\message{back}
        \everyeof{}X
        """#)
        XCTAssertEqual(doc.messages, ["back"])
    }

    func testPackageEndHookCanReadAnEntirePackage() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"""
            \documentclass{demo}
            \usepackage{outer}
            \begin{document}X\end{document}
            """#,
            "demo.cls": "",
            "outer.sty": #"""
            \ProvidesPackage{outer}
            \AtEndOfPackage{\RequirePackage{inner}\typeout{read-back}}
            \endinput
            \typeout{read-extra}
            """#,
            "inner.sty": #"""
            \ProvidesPackage{inner}
            \typeout{read-inner}
            """#
        ])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("read-") }, ["read-inner", "read-back"])
    }

    func testLoaderLookaheadConsumesTheRequestBeforeTheNextFileOpens() throws {
        let job = EngineJob(project: .memory([
            "package.sty": .text("% first line\n\\extra"),
            "inner.tex": .text("\\first\n\\second")
        ]))
        try job.readFile("package.sty")
        let file = try XCTUnwrap(job.frames.last)
        file.endsLoader = true
        job.state.tokenLists[EngineJob.everyEOFRegister] = [job.controlToken("eof")]
        try job.execute(job.controlToken("endinput"))
        XCTAssertNil(try job.raw(stopAtLoaderEnd: true))
        XCTAssertTrue(job.frames.last === file)
        try job.readFile("inner.tex")
        XCTAssertEqual(try job.raw()?.symbol, .control("first"))
        XCTAssertEqual(try job.raw()?.symbol, .control("second"))
        XCTAssertEqual(try job.raw()?.symbol, .control("eof"))
        XCTAssertEqual(try job.raw()?.symbol, .loaderBoundary)
    }

    func testEndInputReachesTheFileSuspendedDuringAnArgumentScan() throws {
        let job = EngineJob(project: .memory(["main.tex": .text("\\first\n\\extra")]))
        try job.readFile("main.tex")
        try job.scanArgument([]) {
            try job.scanArgument([]) {
                try job.execute(job.controlToken("endinput"))
            }
        }
        XCTAssertEqual(try job.raw()?.symbol, .control("first"))
        XCTAssertNil(try job.raw())
    }

    func testRollbackStopRemainsLocalWhenAnOlderFileEndsEarly() throws {
        let job = EngineJob(project: .memory([
            "current.sty": .text("\\current\n\\extra"),
            "older.sty": .text("\\first\n\\second\n\\extra")
        ]))
        try job.readFile("current.sty")
        // A rollback stops the current version without truncating its replacement.
        let current = try XCTUnwrap(job.frames.last?.reader)
        current.endAfterCurrentLine()
        try job.readFile("older.sty")
        XCTAssertEqual(try job.raw()?.symbol, .control("first"))
        XCTAssertEqual(try job.raw()?.symbol, .control("second"))
        try job.execute(job.controlToken("endinput"))
        XCTAssertEqual(try job.raw()?.symbol, .control("current"))
        XCTAssertNil(try job.raw())
    }
}
