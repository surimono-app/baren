import Foundation
import XCTest
@testable import BarenCore

final class EditorPreambleTests: XCTestCase {
    private var started = EngineClock.start()

    override func setUp() {
        super.setUp()
        started = EngineClock.start()
    }

    private var supported: Bool {
        #if compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) { return true }
        #endif
        return false
    }

    private func project(_ text: String, pre: String = "", join: String = "\n") -> [String: String] {
        let source = #"""
        \documentclass{baren}
        \newcounter{probe}
        \#(pre)
        \begin{document}\typeout{line-\the\inputlineno}
        \ref{dest} \typeout{item-\the\inputlineno}
        \newpage
        \refstepcounter{probe}\label{dest}\#(text)
        \end{document}
        """#
        return ["main.tex": source.replacingOccurrences(of: "\n", with: join)]
    }

    private func compare(_ cache: inout BarenCompilationCache, _ files: [String: String],
                         origins: [String: String] = [:], reader: ReaderPageLayout? = nil,
                         engine: BarenEngineProfile = .standard, resumed: Bool = false, hit: Bool = false,
                         file: StaticString = #filePath, line: UInt = #line) throws {
        let edited = try cache.compileProject(entry: "main.tex", files: files, byteFiles: [:],
                                              origins: origins, engineProfile: engine, readerLayout: reader)
        let fresh = try Baren.compileProject(entry: "main.tex", project: ProjectInputs(files: files, origins: origins),
                                             maxPasses: 5, reusePreamble: false, engineProfile: engine,
                                             readerLayout: reader).output
        XCTAssertEqual(cache.reusedLastCompilation, hit, file: file, line: line)
        if !resumed || started == EngineClock.start() {
            XCTAssertEqual(cache.resumedPreamble, resumed && supported, file: file, line: line)
        }
        XCTAssertEqual(try Baren.json(edited.document), try Baren.json(fresh.document), file: file, line: line)
        XCTAssertEqual(edited.document.messages, fresh.document.messages, file: file, line: line)
        XCTAssertEqual(edited.auxiliary.logOnly, fresh.auxiliary.logOnly, file: file, line: line)
        if files["main.tex"]?.contains("typeout{line-") == true {
            XCTAssertTrue(edited.document.messages.contains { $0.contains("line-") },
                          String(describing: edited.document.messages), file: file, line: line)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        XCTAssertEqual(try encoder.encode(edited.auxiliary), try encoder.encode(fresh.auxiliary), file: file, line: line)
    }

    func testEditAfterBoundaryPreservesCountersReferencesAndScalarPositions() throws {
        var cache = BarenCompilationCache()
        try compare(&cache, project("First."))
        try compare(&cache, project("First."), hit: true)
        try compare(&cache, project("Last!", join: "\r\n"), resumed: true)
        try compare(&cache, project("One.\nTwo."), resumed: true)
        try compare(&cache, project("One.\nTwo."), hit: true)
        try compare(&cache, project("One.", pre: #"\def\newtext{X}"#))
        try compare(&cache, project(#"\newtext Two."#, pre: #"\def\newtext{X}"#), resumed: true)
        var comment = project("Changed.")
        comment["main.tex"] = "% Extra\n" + comment["main.tex"]!
        try compare(&cache, comment)
    }

    func testPreambleAndBodyLookupsRemainDependencies() throws {
        var cache = BarenCompilationCache()
        let preamble = #"\InputIfFileExists{optional}{}{\def\heading{None}}"#
        var files = project(#"\heading\input{body}"#, pre: preamble)
        files["body.tex"] = "Monday"
        try compare(&cache, files)
        files["body.tex"] = "Tuesday"
        try compare(&cache, files, resumed: true)
        files["optional.tex"] = #"\def\heading{Present}"#
        try compare(&cache, files)
        files["body.tex"] = "New"
        try compare(&cache, files, resumed: true)
        files["optional.tex"] = #"\def\heading{Changed}"#
        try compare(&cache, files)
        let from = ["optional.tex": "supplied/optional.tex"]
        try compare(&cache, files, origins: from)
        let missing = files.removeValue(forKey: "body.tex")
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: files,
                                                      byteFiles: [:], origins: from))
        files["body.tex"] = missing
        try compare(&cache, files, origins: from)
        try compare(&cache, files, origins: from, hit: true)
    }

    func testChangedKeysAndCopiedSessionsDoNotUseAnOldReader() throws {
        var cache = BarenCompilationCache()
        try compare(&cache, project("Old"))
        var copy = cache
        try compare(&copy, project("Copy"), resumed: true)
        try compare(&cache, project("Old"), hit: true)
        try compare(&copy, project("Edited"), resumed: true)
        try compare(&cache, project("New"), resumed: true)
        let layout = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 10.1, right: 15.2, bottom: 11.3, left: 13.4),
                                      textScalePercent: 120)
        try compare(&cache, project("Reader"), reader: layout)
        try compare(&cache, project("Reflow"), reader: layout, resumed: true)
        try compare(&cache, project("Other"), reader: layout, engine: .pdfTeX)
        try compare(&cache, project("Profile"), reader: layout, engine: .pdfTeX, resumed: true)
    }

    func testSameLineLookaheadAndMainFileMetadataFallBack() throws {
        var cache = BarenCompilationCache()
        func line(_ value: String) -> [String: String] {
            ["main.tex": "\\documentclass{baren}\\begin{document}"+value+"\\end{document}"]
        }
        try compare(&cache, line("North"))
        try compare(&cache, line("South"))
        let pre = #"\edef\length{\pdffilesize{main.tex}}"#
        try compare(&cache, project(#"\length First"#, pre: pre), engine: .pdfTeX)
        try compare(&cache, project(#"\length Larger"#, pre: pre), engine: .pdfTeX)
    }

    func testAdjustedInputBudgetKeepsAllLimits() throws {
        var start = TeXInputBudget()
        XCTAssertTrue(start.charge(11, for: .source("main.tex")))
        XCTAssertTrue(start.charge(9, for: .source("extra.tex")))
        let grow = try XCTUnwrap(start.replacingRootBytes(11, with: 12))
        XCTAssertEqual(grow.bytesRead, 21)
        var fresh = TeXInputBudget()
        XCTAssertTrue(fresh.charge(12, for: .source("main.tex")))
        XCTAssertTrue(fresh.charge(9, for: .source("extra.tex")))
        var restored = grow
        for i in [262_123, 1, 200, 80_000] {
            XCTAssertEqual(restored.charge(i, for: .source("p\(i)")), fresh.charge(i, for: .source("p\(i)")))
            XCTAssertEqual(restored.bytesRead, fresh.bytesRead)
            XCTAssertEqual(restored.stepLimit, fresh.stepLimit)
        }
        XCTAssertNil(restored.replacingRootBytes(12, with: 11))
        let maximum = try XCTUnwrap(start.replacingRootBytes(11, with: 262_144 - 9))
        XCTAssertEqual(maximum.bytesRead, 262_144)
        XCTAssertEqual(maximum.stepLimit, start.stepLimit)
        XCTAssertNil(start.replacingRootBytes(11, with: 262_144 - 8))
        XCTAssertTrue(start.charge(ProjectInputs.jobLimit - 20, for: .data))
        XCTAssertNil(start.replacingRootBytes(11, with: 12))
        XCTAssertEqual(start.replacingRootBytes(11, with: 10)?.bytesRead, ProjectInputs.jobLimit - 1)
    }

    func testFailedEditsCanBeUndoneWithoutPublishingTheFailure() throws {
        var cache = BarenCompilationCache()
        let original = project("Before.")
        try compare(&cache, original)
        let typo = project(#"Text.\undefinedBodyCommand"#)
        func issue(_ call: () throws -> CompilationOutput) -> String {
            do { _ = try call(); XCTFail("Expected an error"); return "" }
            catch { return String(describing: error) }
        }
        let cached = issue { try cache.compileProject(entry: "main.tex", files: typo) }
        let cold = issue { try Baren.compileProject(entry: "main.tex", files: typo) }
        XCTAssertEqual(cached, cold)
        XCTAssertTrue(cached.contains("undefinedBodyCommand"))
        try compare(&cache, original, hit: true)
        try compare(&cache, project("After."), resumed: true)
    }

    func testInterruptedEditAndRetry() async throws {
        var cache = BarenCompilationCache()
        let original = project("Before.")
        try compare(&cache, original)
        let long = project(#"\def\again{\again}\again"#)
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 10) {
            try cache.compileProject(entry: "main.tex", files: long)
        }) { XCTAssertTrue(String(describing: $0).contains("time limit exceeded"), String(describing: $0)) }
        try compare(&cache, original, hit: true)
        let job = Task { [cache] in
            var copy = cache
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try copy.compileProject(entry: "main.tex", files: long)
                XCTFail("Cancelled call returned output")
            } catch is CancellationError {}
            return copy
        }
        var copy = try await job.value
        try compare(&copy, original, hit: true)
        try compare(&copy, project("Retry."), resumed: true)
        try compare(&cache, project("Retry on original."), resumed: true)
    }

    func testClockInPreambleAndIndependentEdits() async throws {
        let pre = #"\time=240 \edef\startTime{\the\time}"#
        var cache = BarenCompilationCache()
        try compare(&cache, project(#"\startTime First"#, pre: pre))
        var working = cache
        try compare(&working, project(#"\startTime Second"#, pre: pre), resumed: true)
        cache = working
        try compare(&cache, project(#"\startTime Third"#, pre: pre), resumed: true)
        let variants = (0..<6).map { project("\\startTime Variant \($0)", pre: pre) }
        let count = try await withThrowingTaskGroup(of: Bool.self) { group in
            for files in variants {
                group.addTask { [cache] in
                    var edit = cache
                    let result = try edit.compileProject(entry: "main.tex", files: files)
                    let resumed = edit.resumedPreamble
                    let full = try Baren.compileProject(entry: "main.tex", files: files)
                    XCTAssertEqual(try Baren.json(result.document), try Baren.json(full.document))
                    let repeated = try edit.compileProject(entry: "main.tex", files: files)
                    XCTAssertEqual(try Baren.json(repeated.document), try Baren.json(full.document))
                    return resumed
                }
            }
            var count = 0
            for try await resumed in group where resumed { count += 1 }
            return count
        }
        if supported && started == EngineClock.start() { XCTAssertGreaterThan(count, 0) }
    }

    func testMetadataReadByPrefixAlsoInvalidatesSubsequentHits() throws {
        var cache = BarenCompilationCache()
        func run(_ text: String, _ seconds: Int64, resume: Bool) throws -> [String] {
            var files = project(text, pre: #"\edef\stamp{\pdffilemoddate{note.tex}}\typeout{Seen-\stamp}"#)
            files["note.tex"] = "Supplied"
            let times = ["note.tex": BarenFileTime(seconds: seconds)]
            let result = try cache.compileProject(entry: "main.tex", files: files, byteFiles: [:],
                                                  fileTimes: times, engineProfile: .pdfTeX)
            let full = try Baren.compileProject(entry: "main.tex", files: files, byteFiles: [:],
                                               fileTimes: times, engineProfile: .pdfTeX)
            XCTAssertFalse(cache.reusedLastCompilation)
            if !resume || started == EngineClock.start() { XCTAssertEqual(cache.resumedPreamble, resume && supported) }
            XCTAssertEqual(try Baren.json(result.document), try Baren.json(full.document))
            return result.document.messages
        }
        let first = try run("Before", 0, resume: false)
        let second = try run("After", 0, resume: true)
        XCTAssertEqual(first, second)
        let third = try run("After", 3600, resume: false)
        XCTAssertNotEqual(second, third)
    }

    func testRevalidatingPrefixRecordsSpellingOptionalInputAndStockMetrics() throws {
        let inputs = try ProjectInputs(files: ["main.tex": "Source"], stockTimesMetric: Data([1]))
        let before = InputDependencies(editor: inputs, rootQuery: "main.tex")
        let prefix = ProjectInputs.recording(inputs, before)
        _ = try prefix.readIfPresent("main.tex")
        _ = try prefix.readIfPresent("extra.tex", conditional: true)
        _ = try prefix.distributionStockMetric("ptmr8t")
        _ = try prefix.distributionStockMetric("ptmrc8t")
        try prefix.checkPathSpelling("K.txt")
        let next = InputDependencies(editor: inputs, rootQuery: "main.tex")
        let recorded = ProjectInputs.recording(inputs, next)
        _ = try recorded.readIfPresent("main.tex")
        XCTAssertTrue(try RecordedInputs(before).match(recorded, excludingRoot: "main.tex"))
        XCTAssertEqual(before.spellingOnly, next.spellingOnly)
        XCTAssertEqual(next.spellingOnly, ["K.txt"])
        XCTAssertEqual(next.conditionalOnly, ["extra.tex"])
        XCTAssertEqual(Set(next.stockMetrics.keys), ["ptmr8t", "ptmrc8t"])
        let observed = RecordedInputs(next)
        for extra in [["extra.tex": "New"], ["\u{212a}.txt": "Alias"]] {
            let files = extra.merging(["main.tex": "Source"]) { _, a in a }
            XCTAssertFalse(try observed.match(ProjectInputs(files: files, stockTimesMetric: Data([1]))))
        }
        XCTAssertFalse(try observed.match(ProjectInputs(files: ["main.tex": "Source"], stockTimesMetric: Data([2]))))
    }

    func testSecondPassCancellationAfterRestoringFirstPass() async throws {
        let initial = project("First.")
        let edited = project("Next page.")
        let task = Task.detached { () throws -> Bool in
            func input(_ files: [String: String]) throws -> ProjectInputs {
                let inputs = try ProjectInputs(files: files)
                return .recording(inputs, InputDependencies(editor: inputs, rootQuery: "main.tex"))
            }
            let start = EngineClock.start()
            let first = EditorPreamble()
            let job = try Baren.compileProject(entry: "main.tex", project: input(initial), maxPasses: 5,
                                               editorPreamble: first)
            guard job.output.auxiliary.passes > 1 else { return false }
            let next = EditorPreamble()
            next.prior = first
            do {
                _ = try Baren.compileProject(entry: "main.tex", project: input(edited), maxPasses: 5,
                                             editorPreamble: next, onEvent: { event in
                    if case .startedPass(2) = event { withUnsafeCurrentTask { $0?.cancel() } }
                })
                return false
            } catch is CancellationError {
                return Task.isCancelled && (next.resumed || start != EngineClock.start())
            }
        }
        let stopped = try await task.value
        XCTAssertTrue(stopped)
    }

    func testIncludedChapterUndoAndLossOfAccess() throws {
        var cache = BarenCompilationCache()
        var initial = project(#"\input{body}"#)
        initial["body.tex"] = "Chapter."
        try compare(&cache, initial)
        var failed = initial
        failed["body.tex"] = #"\undefinedChapter"#
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: failed))
        try compare(&cache, initial, hit: true)
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: failed))
        initial["body.tex"] = "New chapter."
        try compare(&cache, initial, resumed: true)
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: failed, byteFiles: [:],
                                                      origins: ["body.tex": "other/body.tex"]))
        try compare(&cache, initial)
        failed.removeValue(forKey: "body.tex")
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: failed))
        try compare(&cache, initial)
    }

    func testSourceReadingAndBudgetFallbacks() throws {
        var cache = BarenCompilationCache()
        func escaped(_ text: String, _ line: String) -> [String: String] {
            var source = project(text, pre: #"\endlinechar=-1 \relax"#)
            source["main.tex"] = source["main.tex"]!.replacingOccurrences(of: #"\begin{document}"#,
                                                                         with: #"\begin{document}"# + line)
            return source
        }
        try compare(&cache, escaped("Body.", "^^41"))
        try compare(&cache, escaped("Edit.", "^^42"))
        try compare(&cache, escaped("Last.", "^^42"), resumed: true)
        let pre = #"\openin0=main.tex \closein0"#
        try compare(&cache, project("Read.", pre: pre))
        try compare(&cache, project("Read again.", pre: pre))
        try compare(&cache, project("Short."))
        let large = project("Long.%" + String(repeating: "x", count: 262_144))
        try compare(&cache, large)
        try compare(&cache, project("Short again."))
        var bytes = Data(project("Short.")["main.tex"]!.utf8)
        bytes.append(contentsOf: [10, 37, 255])
        let raw = ["main.tex": bytes]
        let edited = try cache.compileProject(entry: "main.tex", files: [:], byteFiles: raw)
        XCTAssertFalse(cache.resumedPreamble)
        XCTAssertFalse(cache.reusedLastCompilation)
        let fresh = try Baren.compileProject(entry: "main.tex", project: ProjectInputs(files: [:], byteFiles: raw),
                                             maxPasses: 5, reusePreamble: false)
        XCTAssertEqual(try Baren.json(edited.document), try Baren.json(fresh.output.document))
        try compare(&cache, project("Back to text."))
    }

    func testInternalCallCannotMixPreamblesAcrossContexts() throws {
        let layout = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                      marginsMM: .init(top: 8.1, right: 11.2, bottom: 13.4, left: 13.4))
        func recorded(_ body: String) throws -> ProjectInputs {
            var source = project(body, pre: #"\input{defs}"#)
            source["defs.tex"] = #"\def\titleword{Heading}"#
            let raw = try ProjectInputs(files: source)
            return .recording(raw, InputDependencies(editor: raw, rootQuery: "main.tex"))
        }
        let first = EditorPreamble()
        _ = try Baren.compileProject(entry: "main.tex", project: recorded("One."), maxPasses: 5,
                                     editorPreamble: first)
        func check(font: BarenFontProfile = .bundled, engine: BarenEngineProfile = .standard,
                   reader: ReaderPageLayout? = nil, capture: Bool = false) throws {
            let next = EditorPreamble()
            next.prior = first
            let result = try Baren.compileProject(entry: "main.tex", project: recorded("Two."), maxPasses: 5,
                                                  captureInputs: capture, fontProfile: font, engineProfile: engine,
                                                  readerLayout: reader, editorPreamble: next)
            let fresh = try Baren.compileProject(entry: "main.tex", project: recorded("Two."), maxPasses: 5,
                                                 captureInputs: capture, reusePreamble: false, fontProfile: font,
                                                 engineProfile: engine, readerLayout: reader)
            XCTAssertFalse(next.resumed)
            XCTAssertEqual(try Baren.json(result.output.document), try Baren.json(fresh.output.document))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            XCTAssertEqual(try encoder.encode(result.portable), try encoder.encode(fresh.portable))
        }
        try check(reader: layout)
        try check(engine: .pdfTeX)
        try check(font: .computerModern)
        try check(capture: true)
    }

    func testIndependentDescendantsOfCopiedCache() async throws {
        var original = BarenCompilationCache()
        try compare(&original, project("Ancestor."))
        var forks: [BarenCompilationCache] = []
        for index in 0..<4 {
            var branch = original
            try compare(&branch, project("Branch \(index)."), resumed: true)
            forks.append(branch)
        }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, branch) in forks.enumerated() {
                let source = project("Leaf \(index).")
                group.addTask {
                    var copy = branch
                    let result = try copy.compileProject(entry: "main.tex", files: source)
                    let fresh = try Baren.compileProject(entry: "main.tex", project: ProjectInputs(files: source),
                                                         maxPasses: 5, reusePreamble: false)
                    XCTAssertEqual(try Baren.json(result.document), try Baren.json(fresh.output.document))
                }
            }
            try await group.waitForAll()
        }
        try compare(&original, project("Ancestor."), hit: true)
    }
}
