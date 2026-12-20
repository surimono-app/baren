import Foundation
import XCTest
@testable import BarenCore

final class PassPreambleTests: XCTestCase {
    private let body = #"""
    \newcounter{probe}
    \begin{document}\typeout{body-\the\inputlineno}
    \ref{dest}\newpage
    \refstepcounter{probe}\label{dest}End.
    \end{document}
    """#

    private func run(_ source: String, extra: [String: String] = [:], reuse: Bool = true,
                     reader: ReaderPageLayout? = nil, passes: Int = 5) throws -> Baren.MeasuredOutput {
        var files = extra
        files["main.tex"] = source
        return try Baren.compileProject(entry: "main.tex", project: ProjectInputs(files: files),
                                        maxPasses: passes, captureInputs: true, reusePreamble: reuse,
                                        readerLayout: reader)
    }

    private func compare(_ cached: Baren.MeasuredOutput, _ fresh: Baren.MeasuredOutput,
                         reused: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(cached.work.reusedPreambles, reused, file: file, line: line)
        var work = cached.work
        work.reusedPreambles = 0
        XCTAssertEqual(work, fresh.work, file: file, line: line)
        XCTAssertEqual(cached.events, fresh.events, file: file, line: line)
        XCTAssertEqual(try Baren.json(cached.output.document), try Baren.json(fresh.output.document),
                       file: file, line: line)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(cached.output.auxiliary), try encoder.encode(fresh.output.auxiliary),
                       file: file, line: line)
        XCTAssertEqual(try encoder.encode(cached.portable), try encoder.encode(fresh.portable),
                       file: file, line: line)
    }

    func testRevalidationKeepsEveryPassAndAllWorkCharges() throws {
        let source = #"""
        \documentclass{baren}
        \input{defs}
        \typeout{preamble}
        \AtBeginDocument{\typeout{start-\marker}}
        """# + "\n" + body
        let files = ["defs.tex": #"\def\marker{value}"#]
        let layout = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 13.2, right: 14.4, bottom: 15.1, left: 11.6),
                                      textScalePercent: 120)
        for reader in [nil, layout] {
            let cached = try run(source, extra: files, reader: reader)
            XCTAssertEqual(cached.work.passes, 2)
            XCTAssertTrue(cached.output.document.messages.contains("start-value"))
            try compare(cached, run(source, extra: files, reuse: false, reader: reader), reused: 1)
        }
        try compare(run(source, extra: files, passes: 1),
                    run(source, extra: files, reuse: false, passes: 1), reused: 0)
    }

    func testAnInheritedFileCanShadowAnEarlierMiss() throws {
        for name in ["main.aux", "./main.aux"] {
            let source = "\\documentclass{baren}\n\\IfFileExists{\(name)}{\\typeout{found}}{\\typeout{missing}}\n" + body
            let cached = try run(source)
            XCTAssertTrue(cached.output.document.messages.contains("found"))
            try compare(cached, run(source, reuse: false), reused: 0)
        }
    }

    func testSpellingCollisionWithGeneratedFileCannotBypassTheDiagnostic() throws {
        let files = ["caf\u{e9}.aux": ""]
        let differentBytes = "cafe\u{301}.aux"
        XCTAssertThrowsError(try ProjectInputs.checkPathSpelling(differentBytes, in: files))
        for prefix in ["", "./"] {
            let reads = InputDependencies()
            reads.record(prefix + differentBytes, nil, conditional: true)
            XCTAssertTrue(RecordedInputs(reads).overlaps(files))
        }

        // The virtual project is case sensitive, including on macOS.
        let source = "\\documentclass{baren}\n\\IfFileExists{MAIN.aux}{\\typeout{upper}}{\\typeout{missing}}\n" + body
        let result = try run(source)
        XCTAssertTrue(result.output.document.messages.contains("missing"))
        try compare(result, run(source, reuse: false), reused: 1)
    }

    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [String] = []
        var values: [String] {
            lock.lock()
            defer { lock.unlock() }
            return events
        }
        func record(_ event: CompilationEvent) {
            lock.lock()
            defer { lock.unlock() }
            switch event {
            case .startedPass(let pass): events.append("start \(pass)")
            case .wroteVirtualFile(let path): events.append("write \(path)")
            }
        }
    }

    func testProgressAndDeferredWritesKeepTheirOrder() throws {
        let source = "\\documentclass{baren}\n\\typeout{preamble}\n" + body
        func trial(_ reuse: Bool, _ progress: Progress) throws -> Baren.MeasuredOutput {
            try Baren.compileProject(entry: "main.tex", project: ProjectInputs(files: ["main.tex": source]),
                                     maxPasses: 5, reusePreamble: reuse, onEvent: { progress.record($0) })
        }
        let cached = Progress(), full = Progress()
        try compare(trial(true, cached), trial(false, full), reused: 1)
        XCTAssertTrue(full.values.contains("start 2"))
        XCTAssertTrue(full.values.contains("write main.aux"))
        XCTAssertEqual(cached.values, full.values)
    }

    func testBodyMutationsCannotLeakIntoTheSecondRestore() throws {
        let source = #"""
        \documentclass{baren}
        \makeatletter\def\saved{0}\def\marker{original}
        \begin{document}
        \typeout{start-\marker-\saved}\noindent\saved
        \gdef\marker{changed}
        \count255=\saved\relax\ifnum\count255<2\relax\advance\count255 1\relax\fi
        \immediate\write\@auxout{\string\gdef\string\saved{\the\count255}}
        \end{document}
        """#
        let result = try run(source)
        XCTAssertEqual(result.work.passes, 3)
        XCTAssertTrue(result.output.document.messages.contains("start-original-2"))
        try compare(result, run(source, reuse: false), reused: 2)
    }

    #if !os(WASI)
    func testCurrentFilesWinAfterThePassCallback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = "\\documentclass{baren}\n\\InputIfFileExists{local.tex}{}{\\def\\word{missing}}\n" +
                     "\\AtBeginDocument{\\typeout{value-\\word}}\n" + body
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        let file = root.appendingPathComponent("local.tex")
        func fresh(_ value: String?) throws {
            if let value { try Data("\\def\\word{\(value)}".utf8).write(to: file) }
            else if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
        try fresh("unchanged")
        func disk(_ reuse: Bool) throws -> Baren.MeasuredOutput {
            try Baren.compileProject(entry: "main.tex", project: .directory(root), maxPasses: 5,
                                     captureInputs: true, reusePreamble: reuse)
        }
        try compare(disk(true), disk(false), reused: 1)

        for (start, end) in [("first", "second"), (nil, "created"), ("original", nil)] as [(String?, String?)] {
            let change: @Sendable (CompilationEvent) -> Void = { event in
                if case .startedPass(2) = event {
                    do {
                        if let end { try Data("\\def\\word{\(end)}".utf8).write(to: file) }
                        else { try FileManager.default.removeItem(at: file) }
                    } catch { XCTFail(String(describing: error)) }
                }
            }
            func trial(_ reuse: Bool) throws -> Baren.MeasuredOutput {
                try fresh(start)
                return try Baren.compileProject(entry: "main.tex", project: .directory(root), maxPasses: 5,
                                                captureInputs: true, reusePreamble: reuse, onEvent: change)
            }
            let result = try trial(true)
            XCTAssertTrue(result.output.document.messages.contains("value-" + (end ?? "missing")))
            try compare(result, trial(false), reused: 0)
        }
    }
    #endif

    func testImmediateWritesAndOpenGroupsUseFullInterpreter() throws {
        let prefix = "\\documentclass{baren}\n"
        let writer = #"""
        \newwrite\notes
        \immediate\openout\notes=notes.txt
        \immediate\write\notes{message}\immediate\closeout\notes
        """#
        let source = prefix + writer + "\n" + body
        let result = try run(source)
        XCTAssertEqual(result.output.auxiliary.files["notes.txt"], "message\n")
        try compare(result, run(source, reuse: false), reused: 0)
        let grouped = prefix + "\\begingroup\n" + body.replacingOccurrences(of: "\\begin{document}", with: "\\begin{document}\\endgroup")
        try compare(run(grouped), run(grouped, reuse: false), reused: 0)
    }

    func testReaderCursorIncludesPendingByteAndEndLineState() throws {
        let point = SourcePoint(file: "prefix.tex", line: 1, column: 1)
        var categories = TeXCategories()
        categories["\u{c3}"] = 13
        let reader = TeXReader(file: point.file, text: "é^^61b\nnext\n")
        XCTAssertEqual(try reader.next(categories: categories)?.symbol, .active("\u{c3}"))
        let restored = TeXReader(copying: reader)
        var tokens = 0
        while let first = try reader.next(categories: categories, endLineCharacter: 13) {
            let copy = try XCTUnwrap(restored.next(categories: categories, endLineCharacter: 13))
            XCTAssertEqual(first.symbol, copy.symbol)
            XCTAssertEqual(first.point, copy.point)
            tokens += 1
        }
        XCTAssertGreaterThan(tokens, 3)
        XCTAssertNil(try restored.next(categories: categories, endLineCharacter: 13))
    }
}
