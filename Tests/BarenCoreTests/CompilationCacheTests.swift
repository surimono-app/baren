import Foundation
import XCTest
@testable import BarenCore

final class CompilationCacheTests: XCTestCase {
    func testClockTraceRecordsOnlyReadRegistersAcrossPasses() throws {
        let cases: [(String, EngineClock.Fields)] = [
            ("Text", []), (#"\the\year"#, .year), (#"\number\month"#, .month),
            (#"\ifnum\day>0 Yes\else No\fi"#, .day),
            (#"\the\time"#, .minutes), (#"\the\year-\the\month-\the\day"#, [.year, .month, .day]),
            (#"\iffalse\the\time\fi\the\year"#, .year),
            (#"\global\time=32 \the\time"#, .minutes)
        ]
        for (body, expected) in cases {
            let reads = InputDependencies()
            let project = try ProjectInputs(files: ["main.tex": body])
            _ = try Baren.compileProject(entry: "main.tex", project: .recording(project, reads), maxPasses: 1)
            XCTAssertEqual(reads.clockFields, expected, body)
            XCTAssertEqual(reads.readClock, !expected.isEmpty)
        }
        let source = #"""
        \documentclass{baren}
        \edef\edition{\the\year}
        \begin{document}
        \edition \the\day. See \pageref{end}.
        \newpage End\label{end}
        \end{document}
        """#
        let reads = InputDependencies()
        let project = try ProjectInputs(files: ["main.tex": source])
        let result = try Baren.compileProject(entry: "main.tex", project: .recording(project, reads), maxPasses: 5)
        XCTAssertGreaterThan(result.output.auxiliary.passes, 1)
        XCTAssertEqual(reads.clockFields, [.year, .day])
    }

    func testClockTraceSurvivesFirstPassOnlyReadAndEditedPreambleRestore() throws {
        let originalClock = EngineClock.start()
        func run(_ text: String, prior: EditorPreamble? = nil) throws -> EditorPreamble {
            let source = #"""
            \documentclass{baren}
            \edef\edition{\the\year}
            \begin{document}
            \makeatletter
            \ifcsname r@target\endcsname
              \edef\knownDay{\the\day}
            \else
              \edef\initialMonth{\the\month}
            \fi
            \makeatother
            \edition. \#(text). See page \pageref{target}.
            \newpage End\label{target}
            \end{document}
            """#
            let project = try ProjectInputs(files: ["main.tex": source])
            let reads = InputDependencies(editor: project, rootQuery: "main.tex")
            let slot = EditorPreamble()
            slot.prior = prior
            let result = try Baren.compileProject(entry: "main.tex", project: .recording(project, reads),
                                                  maxPasses: 5, editorPreamble: slot)
            XCTAssertGreaterThan(result.output.auxiliary.passes, 1)
            // Month is read only without the label, day only after it is known.
            // Year survives a body edit even though the saved definition is not rerun.
            XCTAssertEqual(reads.clockFields, [.year, .month, .day])
            return slot
        }
        let first = try run("Start")
        let next = try run("Edited", prior: first)
        if originalClock == EngineClock.start() { XCTAssertTrue(next.resumed) }
    }

    func testClockTraceRequiresEachObservedValueAndSkipsTheRest() {
        let start = EngineClock(minutes: 75, day: 1, month: 2, year: 2025)
        let later = EngineClock(minutes: 76, day: 1, month: 2, year: 2025)
        let tomorrow = EngineClock(minutes: 75, day: 2, month: 2, year: 2025)
        let nextMonth = EngineClock(minutes: 75, day: 1, month: 3, year: 2025)
        let nextYear = EngineClock(minutes: 75, day: 1, month: 2, year: 2026)
        let changes: [(EngineClock.Fields, EngineClock)] = [
            (.minutes, later), (.day, tomorrow), (.month, nextMonth), (.year, nextYear)
        ]
        for mask in 0..<16 {
            let fields = EngineClock.Fields(rawValue: UInt8(mask))
            XCTAssertTrue(fields.matches(start, start))
            for (field, clock) in changes {
                XCTAssertEqual(fields.matches(start, clock), !fields.contains(field))
            }
        }
        var consulted = false
        func now() -> EngineClock { consulted = true; return later }
        XCTAssertTrue(EngineClock.Fields().matches(start, now()))
        XCTAssertFalse(consulted)
    }

    func testMissingExtensionlessCandidatesAndReplacements() throws {
        var cache = BarenCompilationCache()
        let source = #"\InputIfFileExists{optional}{}{\typeout{none}}X"#
        var files = ["main.tex": source]
        func check(_ message: String, reuse: Bool) throws {
            let actual = try cache.compileProject(entry: "main.tex", files: files)
            XCTAssertTrue(actual.document.messages.contains(message), "\(actual.document.messages)")
            XCTAssertEqual(cache.reusedLastCompilation, reuse)
            let fresh = try Baren.compileProject(entry: "main.tex", files: files)
            XCTAssertEqual(try Baren.json(actual.document), try Baren.json(fresh.document))
            XCTAssertEqual(actual.auxiliary.files, fresh.auxiliary.files)
        }
        try check("none", reuse: false)
        files["unrelated.txt"] = "does not affect this job"
        try check("none", reuse: true)
        files["optional.tex"] = #"\typeout{with extension}"#
        try check("with extension", reuse: false)
        files["optional"] = #"\typeout{first match}"#
        try check("first match", reuse: false)
        files["optional.tex"] = #"\typeout{shadowed}"#
        try check("first match", reuse: true)
        files["optional"] = nil
        try check("shadowed", reuse: false)
        files["optional.tex"] = nil
        try check("none", reuse: false)
    }

    func testExplicitDriversTrackExtensionlessAndDottedFallbackAndIgnoreShadowedBytes() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for name in ["optional", "optional.cfg"] {
                var cache = BarenCompilationCache()
                var files = ["main.tex": #"\InputIfFileExists{\#(name)}{}{\typeout{none}}X"#,
                             name: #"\typeout{bare}"#]
                func check(_ expected: String, reuse: Bool) throws {
                    let actual = try cache.compileProject(entry: "main.tex", files: files, engineProfile: profile)
                    XCTAssertTrue(actual.document.messages.contains(expected))
                    XCTAssertEqual(actual.document.inputs, ["main.tex", expected == "tex" ? name + ".tex" : name])
                    XCTAssertEqual(cache.reusedLastCompilation, reuse)
                    let fresh = try Baren.compileProject(entry: "main.tex", files: files, engineProfile: profile)
                    XCTAssertEqual(try Baren.json(actual.document), try Baren.json(fresh.document))
                    XCTAssertEqual(actual.auxiliary.files, fresh.auxiliary.files)
                }
                try check("bare", reuse: false)
                files[name + ".tex"] = #"\typeout{tex}"#
                try check("tex", reuse: false)
                files[name] = #"\typeout{changed}"#
                try check("tex", reuse: true)
                files[name + ".tex"] = nil
                try check("changed", reuse: false)
            }
        }
    }

    func testUnicodeSpellingAndFailedBuildDoNotReuseAnIncorrectOutput() throws {
        var cache = BarenCompilationCache()
        let before = "\\typeout{caf\u{e9}}X"
        let after = "\\typeout{cafe\u{301}}X"
        XCTAssertEqual(before, after)
        _ = try cache.compileProject(entry: "main.tex", files: ["main.tex": before])
        let changed = try cache.compileProject(entry: "main.tex", files: ["main.tex": after])
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertEqual(changed.document.messages[0].utf8.map { $0 }, Array("cafe\u{301}".utf8))
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", files: ["main.tex": #"\noSuchBarenCommand"#]))
        _ = try cache.compileProject(entry: "main.tex", files: ["main.tex": after])
        XCTAssertTrue(cache.reusedLastCompilation)
    }

    func testWriteOnlyNameCannotBypassSpellingCheckOnAnEditorHit() throws {
        // U+212A is canonically equivalent to ASCII K, so even an
        // all-ASCII output path needs its original spelling rechecked.
        for (name, alias) in [("caf\u{e9}.txt", "cafe\u{301}.txt"), ("K.txt", "\u{212a}.txt")] {
            for portable in [false, true] {
                let source = "\\immediate\\openout3=\(name) \\immediate\\write3{note}\\immediate\\closeout3 Done"
                var files = ["main.tex": source]
                let origins = portable ? ["main.tex": "project/main.tex"] : [:]
                var cache = BarenCompilationCache()
                func compile() throws -> CompilationOutput {
                    try cache.compileProject(entry: "main.tex", files: files, byteFiles: [:], origins: origins)
                }
                _ = try compile()
                files[name] = "Same spelling, never read."
                _ = try compile()
                XCTAssertTrue(cache.reusedLastCompilation)
                files.removeValue(forKey: name)
                files[alias] = "Other spelling."
                var expected: String?
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: files,
                                                              byteFiles: [:], origins: origins)) {
                    expected = String(describing: $0)
                }
                XCTAssertTrue(expected?.contains("Canonically equivalent Unicode filenames") == true)
                XCTAssertThrowsError(try compile()) { XCTAssertEqual(String(describing: $0), expected) }
                files.removeValue(forKey: alias)
                XCTAssertEqual(try compile().document.pages.count, 1)
            }
        }
    }

    func testSpellingObservationsAreBoundedAndFollowLookups() throws {
        let reads = InputDependencies(editor: .memory([:]))
        let project = ProjectInputs.recording(.memory([:]), reads)
        try project.checkPathSpelling("a.tex")
        XCTAssertEqual(reads.spellingOnly, ["a.tex"])
        XCTAssertTrue(RecordedInputs(reads).overlaps(["a.tex": "generated"]))
        XCTAssertFalse(RecordedInputs(reads).overlaps(["b.tex": "other"]))
        for _ in 0..<2 {
            _ = try project.readIfPresent("./a.tex")
            XCTAssertTrue(reads.spellingOnly.isEmpty)
        }
        try project.checkPathSpelling("K.txt")
        try project.checkPathSpelling("\u{212a}.txt")
        XCTAssertFalse(reads.cacheable)

        let miss = InputDependencies(editor: .memory([:]))
        let source = ProjectInputs.recording(.memory([:]), miss)
        XCTAssertNil(try source.readIfPresent("caf\u{e9}.txt", conditional: true))
        try source.checkPathSpelling("cafe\u{301}.txt")
        XCTAssertFalse(miss.cacheable)

        let bounded = InputDependencies(editor: .memory([:]))
        for i in 0..<1024 { bounded.recordSpelling("out-\(i)") }
        bounded.recordSpelling("out-0")
        XCTAssertTrue(bounded.cacheable)
        bounded.recordSpelling("overflow")
        XCTAssertFalse(bounded.cacheable)
    }

    func testPassCountEntryAndReaderSettingsAreDependencies() throws {
        var cache = BarenCompilationCache()
        let source = #"\documentclass{baren}\begin{document}Text \ref{a}\label{a}\end{document}"#
        let files = ["a.tex": source, "b.tex": source]
        let short = try cache.compileProject(entry: "a.tex", files: files, maxPasses: 1)
        let stable = try cache.compileProject(entry: "a.tex", files: files)
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertEqual(short.auxiliary.passes, 1)
        XCTAssertGreaterThan(stable.auxiliary.passes, short.auxiliary.passes)
        let hit = try cache.compileProject(entry: "a.tex", files: files)
        XCTAssertTrue(cache.reusedLastCompilation)
        XCTAssertEqual(hit.auxiliary.files, stable.auxiliary.files)
        _ = try cache.compileProject(entry: "b.tex", files: files)
        XCTAssertFalse(cache.reusedLastCompilation)
        let layout = ReaderPageLayout(paperWidthMM: 210, paperHeightMM: 297,
                                      marginsMM: .init(top: 20, right: 22, bottom: 20, left: 22),
                                      textScalePercent: 140)
        let adjusted = try cache.compileProject(entry: "b.tex", files: files, readerLayout: layout)
        XCTAssertFalse(cache.reusedLastCompilation)
        let fresh = try Baren.compileProject(entry: "b.tex", files: files, readerLayout: layout)
        XCTAssertEqual(try Baren.json(adjusted.document), try Baren.json(fresh.document))
        _ = try cache.compileProject(entry: "b.tex", files: files, readerLayout: layout)
        XCTAssertTrue(cache.reusedLastCompilation)
        _ = try cache.compileProject(entry: "b.tex", files: files, fontProfile: .computerModern, readerLayout: layout)
        XCTAssertFalse(cache.reusedLastCompilation)
    }

    func testDistributionPriorityShadowingAdditionsDeletionAndAmbiguity() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: base) }
        let project = base.appendingPathComponent("project")
        let tree = base.appendingPathComponent("dist")
        func write(_ root: URL, _ path: String, _ text: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        try write(project, "main.tex", #"\input{dep.tex}X"#)
        try write(tree, "tex/generic/a/dep.tex", #"\typeout{installed}"#)
        var cache = BarenCompilationCache()
        func check(_ message: String, reuse: Bool) throws {
            let compiled = try cache.compileProject(entry: "main.tex", root: project, texmf: tree)
            XCTAssertTrue(compiled.document.messages.contains(message))
            XCTAssertEqual(cache.reusedLastCompilation, reuse)
        }
        try check("installed", reuse: false)
        try check("installed", reuse: true)
        // Even identical TeX text from a higher priority origin is a new resolution.
        try write(tree, "tex/latex/b/dep.tex", #"\typeout{installed}"#)
        try check("installed", reuse: false)
        try write(project, "dep.tex", #"\typeout{local}"#)
        try check("local", reuse: false)
        try write(tree, "tex/latex/c/dep.tex", #"\typeout{ambiguous}"#)
        try check("local", reuse: true)
        try fm.removeItem(at: project.appendingPathComponent("dep.tex"))
        XCTAssertThrowsError(try cache.compileProject(entry: "main.tex", root: project, texmf: tree)) {
            XCTAssertTrue(String(describing: $0).contains("Ambiguous"))
        }
        try write(project, "main.tex", #"\typeout{no dependency}X"#)
        try check("no dependency", reuse: false)
        try check("no dependency", reuse: true)
    }
}
