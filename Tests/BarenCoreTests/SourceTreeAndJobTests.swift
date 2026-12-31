import Foundation
import XCTest
@testable import BarenCore

final class SourceTreeAndJobTests: XCTestCase {
    private func withTree(_ block: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("project"), tree = root.appendingPathComponent("dist")
        let fm = FileManager.default
        try fm.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let installed = ["tex/latex/toolkit/preset.sty":"\\typeout{latex}",
                         "tex/latex-dev/toolkit/preset.sty":"\\typeout{development}",
                         "tex/generic/toolkit/preset.sty":"\\typeout{generic}"]
        for (filename, text) in installed {
            let url = tree.appendingPathComponent(filename)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to:url)
        }
        try Data(#"\documentclass{baren}\usepackage{preset}\begin{document}Text\end{document}"#.utf8)
            .write(to: project.appendingPathComponent("paper.tex"))
        try block(project, tree)
    }

    #if os(macOS)
    func testDistributionUnderTemporaryDirectoryAlias() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: "/tmp").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let path = "tex/latex/deep/package/article.cls"
        let file = root.appendingPathComponent(path)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("class".utf8).write(to: file)
        for base in [root, URL(fileURLWithPath: "/private" + root.path)] {
            let tree = try TeXSourceTree(root: base)
            XCTAssertEqual(try tree.read("article.cls")?.origin, "texmf-dist/" + path)
        }
    }
    #endif

    func testDistributionKeepsSiblingsAcrossChangesInDepthAndArea() throws {
        try withTree { _, root in
            let files = [
                "tex/latex/deep/a/b/c/shared.sty",
                "tex/latex/deep/unrelated/leaf.cls",
                "tex/latex/main.tex",
                "tex/latex/日本語 #1/章/別紙.tex",
                "tex/generic/a/shared.sty",
                "tex/plain/simple/empty.dat",
                "tex/latex-dev/replacement/ignored.tex",
                "tex/luatex/a/deeper/ignored.sty",
                "tex/platex/local/preset.fd",
                "tex/uplatex/short.clo",
                "bibtex/bst/first/editorial/plain.bst",
                "bibtex/bst/first/sister.bst",
                "bibtex/bst/direct.bst",
                "bibtex/bst/deep/unused.tex",
            ]
            for path in files {
                let file = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(path.utf8).write(to: file)
            }
            for profile in [BarenEngineProfile.standard, .pTeX, .upTeX] {
                let distribution = try TeXSourceTree(root: root, engineProfile: profile)
                var expected = ["preset.sty": ["tex/generic/toolkit/preset.sty", "tex/latex/toolkit/preset.sty"]]
                for path in files {
                    let components = path.split(separator: "/")
                    switch components[1] {
                    case "latex-dev", "luatex": continue
                    case "platex" where profile == .standard: continue
                    case "uplatex" where profile != .upTeX: continue
                    default: break
                    }
                    if path.hasSuffix(".dat") || path.hasSuffix("unused.tex") { continue }
                    expected[String(try XCTUnwrap(components.last)), default: []].append(path)
                }
                XCTAssertEqual(distribution.paths.mapValues { $0.sorted() }, expected.mapValues { $0.sorted() })
                XCTAssertEqual(try distribution.read("shared.sty")?.origin, "texmf-dist/tex/latex/deep/a/b/c/shared.sty")
                XCTAssertEqual(try distribution.read("sister.bst")?.origin, "texmf-dist/bibtex/bst/first/sister.bst")
            }
        }
    }

    func testExplicitSourceTreePrecedenceAndPortableProject() throws {
        try withTree { project, tree in
            let build = try Baren.compileProject(entry:"paper.tex", root:project, texmf:tree)
            XCTAssertEqual(build.document.messages, ["latex"])
            XCTAssertEqual(build.document.inputs, ["paper.tex","preset.sty"])
            let packed = try Baren.portableProject(entry:"paper.tex", root:project, texmf:tree)
            XCTAssertEqual(packed.origins["preset.sty"], "texmf-dist/tex/latex/toolkit/preset.sty")
            let other = try Baren.compile(entry:packed.entry, files:packed.files)
            XCTAssertEqual(try Baren.json(build.document), try Baren.json(other))
            try Data(#"\typeout{local}"#.utf8).write(to:project.appendingPathComponent("preset.sty"))
            let local = try Baren.compileProject(entry:"paper.tex", root:project, texmf:tree)
            XCTAssertEqual(local.document.messages, ["local"])
            XCTAssertEqual(try Baren.portableProject(entry:"paper.tex",root:project,texmf:tree).origins["preset.sty"], "preset.sty")
        }
    }

    func testCaptionSubstyleIsPackedOnlyWhenSelectedAndProjectCanOverrideIt() throws {
        try withTree { project, tree in
            let name = "caption-special.sto"
            let path = "tex/latex/toolkit/" + name
            try Data(#"\typeout{installed}"#.utf8).write(to: tree.appendingPathComponent(path))
            let unused = tree.appendingPathComponent("tex/latex/toolkit/unused.sto")
            try Data(#"\typeout{unused}"#.utf8).write(to: unused)
            let source = #"""
            \documentclass{baren}
            \InputIfFileExists{caption-special.sto}{\typeout{found}}{\typeout{absent}}
            \begin{document}X\end{document}
            """#
            try Data(source.utf8).write(to: project.appendingPathComponent("paper.tex"))
            let installed = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(installed.origins[name], "texmf-dist/" + path)
            XCTAssertNil(installed.files["unused.sto"])
            XCTAssertEqual(try Baren.compile(entry: installed.entry, files: installed.files).messages, ["found", "installed"])
            try Data(#"\typeout{local}"#.utf8).write(to: project.appendingPathComponent(name))
            let local = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(local.origins[name], name)
            XCTAssertEqual(try Baren.compile(entry: local.entry, files: local.files).messages, ["found", "local"])
        }
    }

    func testDistributionINIStreamMaintainsScopeOnPortableReplay() throws {
        try withTree { project, tree in
            let name = "locale-example.ini"
            let directory = tree.appendingPathComponent("tex/generic/toolkit/locale/en")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("key = installed\n".utf8).write(to: directory.appendingPathComponent(name))
            try Data("ignored\n".utf8).write(to: directory.appendingPathComponent("unused.ini"))
            let source = #"""
            \documentclass{baren}
            \newread\localestream
            \openin\localestream=./locale-example.ini
            \ifeof\localestream\typeout{local miss}\else\typeout{local scope}\fi
            \closein\localestream
            \openin\localestream=locale-example.ini
            \ifeof\localestream\errmessage{Missing locale}\else
              \begingroup\endlinechar=-1
              \read\localestream to \localeline\typeout{line:[\localeline]}
              \endgroup
            \fi
            \closein\localestream
            \begin{document}Text\end{document}
            """#
            try Data(source.utf8).write(to: project.appendingPathComponent("paper.tex"))

            let installed = try Baren.compileProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(installed.document.messages, ["local miss", "line:[key = installed]"])
            let packed = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(packed.origins[name], "texmf-dist/tex/generic/toolkit/locale/en/" + name)
            XCTAssertEqual(packed.distributionFiles, [name])
            XCTAssertNil(packed.files["unused.ini"])
            let replay = try Baren.compileProject(entry: packed.entry, files: packed.files,
                byteFiles: packed.byteFiles ?? [:], origins: packed.origins,
                distributionFiles: packed.distributionFiles ?? [])
            XCTAssertEqual(try Baren.json(replay.document), try Baren.json(installed.document))
            XCTAssertEqual(replay.auxiliary.files, installed.auxiliary.files)

            try Data("key = project\n".utf8).write(to: project.appendingPathComponent(name))
            let local = try Baren.compileProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(local.document.messages, ["local scope", "line:[key = project]"])
            let copy = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(copy.origins[name], name)
            XCTAssertFalse(copy.distributionFiles?.contains(name) ?? false)
        }
    }

    func testDistributionINIProbeIsCapturedAndInvalidatesCachedLookup() throws {
        try withTree { project, tree in
            let tag = "en-XY"
            let name = "locale-" + tag + ".ini"
            let origin = "tex/generic/toolkit/locale/en/" + name
            let installed = tree.appendingPathComponent(origin)
            try FileManager.default.createDirectory(
                at: installed.deletingLastPathComponent(), withIntermediateDirectories: true)
            let source = #"""
            \documentclass{baren}
            \def\localetag{en-XY}
            \IfFileExists{./locale-\localetag.ini}{\typeout{local hit}}{\typeout{local miss}}
            \IfFileExists{locale-\localetag.ini}{\typeout{bare hit}}{\typeout{bare miss}}
            \begin{document}Text\end{document}
            """#
            try Data(source.utf8).write(to: project.appendingPathComponent("paper.tex"))

            var cache = BarenCompilationCache()
            func messages() throws -> [String] {
                try cache.compileProject(entry: "paper.tex", root: project, texmf: tree,
                                         engineProfile: .dvi).document.messages
            }
            XCTAssertEqual(try messages(), ["local miss", "bare miss"])
            XCTAssertEqual(try messages(), ["local miss", "bare miss"])
            XCTAssertTrue(cache.reusedLastCompilation)

            let bytes = Data("key = value\n".utf8)
            try bytes.write(to: installed)
            XCTAssertEqual(try messages(), ["local miss", "bare hit"])
            XCTAssertFalse(cache.reusedLastCompilation)
            let packed = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree,
                                                   engineProfile: .dvi)
            XCTAssertEqual(packed.origins[name], "texmf-dist/" + origin)
            XCTAssertEqual(packed.distributionFiles, [name])
            let replay = try Baren.compileProject(entry: packed.entry, files: packed.files,
                byteFiles: packed.byteFiles ?? [:], origins: packed.origins,
                distributionFiles: packed.distributionFiles ?? [], engineProfile: .dvi)
            XCTAssertEqual(replay.document.messages, ["local miss", "bare hit"])

            try bytes.write(to: project.appendingPathComponent(name))
            XCTAssertEqual(try messages(), ["local hit", "bare hit"])
            XCTAssertFalse(cache.reusedLastCompilation)
        }
    }

    func testDistributionINIKeepsFileSizeLimit() throws {
        try withTree { project, tree in
            let name = "locale-example.ini"
            let file = tree.appendingPathComponent("tex/generic/toolkit/" + name)
            try Data(repeating: 65, count: ProjectInputs.fileLimit).write(to: file)
            let sources = try ProjectInputs.sources(root: project, texmf: tree)
            XCTAssertEqual(try sources.readIfPresent(name)?.file.byteCount, ProjectInputs.fileLimit)
            try Data(repeating: 65, count: ProjectInputs.fileLimit + 1).write(to: file)
            XCTAssertThrowsError(try sources.readIfPresent(name, conditional: true)) {
                XCTAssertTrue(String(describing: $0).contains("at most 1 MiB"))
            }
        }
    }

    func testDistributionINIRespectsAreaOrderAndQualifiedNames() throws {
        try withTree { project, tree in
            let name = "locale-example.ini"
            let paths = ["tex/generic/toolkit/", "tex/latex/toolkit/", "tex/latex-dev/toolkit/"]
            for path in paths {
                try Data(path.utf8).write(to: tree.appendingPathComponent(path + name))
            }
            try Data("not a source".utf8).write(to: tree.appendingPathComponent("tex/latex-dev/toolkit/hidden.ini"))
            let sources = try ProjectInputs.sources(root: project, texmf: tree)
            XCTAssertEqual(try sources.readIfPresent(name)?.origin, "texmf-dist/tex/latex/toolkit/" + name)
            XCTAssertEqual(try sources.readIfPresent("generic/toolkit/" + name)?.origin,
                           "texmf-dist/tex/generic/toolkit/" + name)
            XCTAssertNil(try sources.readIfPresent("./" + name))
            XCTAssertNil(try sources.readIfPresent("hidden.ini"))

            let other = tree.appendingPathComponent("tex/latex/other")
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
            try Data("other".utf8).write(to: other.appendingPathComponent(name))
            let duplicate = try ProjectInputs.sources(root: project, texmf: tree)
            XCTAssertThrowsError(try duplicate.readIfPresent(name, conditional: true)) {
                XCTAssertTrue(String(describing: $0).contains("Ambiguous TeX distribution source"))
            }
            XCTAssertEqual(try duplicate.readIfPresent("other/" + name)?.origin, "texmf-dist/tex/latex/other/" + name)
        }
    }

    func testJournalSubstyleIsResolvedAndPackedWithItsOrigin() throws {
        try withTree { project, tree in
            let path = "tex/latex/toolkit/aps4-2.rtx"
            try Data(#"\typeout{journal-style}"#.utf8).write(to: tree.appendingPathComponent(path))
            try Data(#"\documentclass{baren}\input{aps4-2.rtx}\begin{document}A\end{document}"#.utf8)
                .write(to: project.appendingPathComponent("paper.tex"))
            let packed = try Baren.portableProject(entry: "paper.tex", root: project, texmf: tree)
            XCTAssertEqual(packed.origins["aps4-2.rtx"], "texmf-dist/" + path)
            XCTAssertEqual(try Baren.compile(entry: packed.entry, files: packed.files).messages, ["journal-style"])
        }
    }

    func testAmbiguousSourcesAndEscapingLinksAreRejected() throws {
        try withTree { project, tree in
            let folder = tree.appendingPathComponent("tex/latex/second")
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let duplicate = folder.appendingPathComponent("preset.sty")
            try Data("duplicate".utf8).write(to:duplicate)
            XCTAssertThrowsError(try Baren.compileProject(entry:"paper.tex",root:project,texmf:tree)) {
                XCTAssertTrue(String(describing:$0).contains("Ambiguous TeX distribution source"))
            }
            try FileManager.default.removeItem(at:duplicate)
            let original = tree.appendingPathComponent("tex/latex/toolkit/preset.sty")
            try FileManager.default.removeItem(at:original)
            try FileManager.default.createSymbolicLink(at:original,withDestinationURL:project.appendingPathComponent("paper.tex"))
            XCTAssertThrowsError(try Baren.compileProject(entry:"paper.tex",root:project,texmf:tree)) {
                XCTAssertTrue(String(describing:$0).contains("outside project"))
            }
        }
    }

    func testDirectoryNamesAndSymlinksInDistributionIndex() throws {
        try withTree { _, tree in
            let fm = FileManager.default
            let base = tree.appendingPathComponent("tex/latex")
            let nested = base.appendingPathComponent("日本語/文書")
            let hidden = base.appendingPathComponent(".private")
            for directory in [nested, hidden] {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data("one".utf8).write(to: directory.appendingPathComponent("sample.cls"))
            }
            try fm.createSymbolicLink(at: base.appendingPathComponent("alias"), withDestinationURL: nested)
            let indexed = try TeXSourceTree(root: tree)
            XCTAssertEqual(indexed.paths["sample.cls"], ["tex/latex/日本語/文書/sample.cls"])
            XCTAssertEqual(try indexed.read("sample.cls")?.text, "one")
        }
    }

    func testBibliographyStylesUseTheirOwnDistributionTree() throws {
        try withTree { project, tree in
            let style = "journal.bst"
            for (path, contents) in [("tex/latex/publisher/", "unrelated TeX input"),
                                     ("bibtex/bst/publisher/", "publisher style")] {
                let area = tree.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: area, withIntermediateDirectories: true)
                try Data(contents.utf8).write(to: area.appendingPathComponent(style))
            }
            let sources = try ProjectInputs.sources(root: project, texmf: tree)
            XCTAssertEqual(try sources.readIfPresent(style)?.origin, "texmf-dist/bibtex/bst/publisher/journal.bst")
            try Data("local style".utf8).write(to: project.appendingPathComponent(style))
            XCTAssertEqual(try sources.read(style).text, "local style")
        }
    }

    func testSameNamedDocumentsHaveIndependentConcurrentStreams() async throws {
        let results = try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for index in 1...24 {
                group.addTask {
                    let source = #"\newwrite\out\immediate\openout\out=same.txt \immediate\write\out{"# + String(index) + #"}\immediate\closeout\out"#
                    let compiled = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
                    return (index, compiled.auxiliary.files["same.txt"] ?? "")
                }
            }
            var results: [Int: String] = [:]
            for try await (index, text) in group { results[index] = text }
            return results
        }
        XCTAssertEqual(results.count, 24)
        for (index, text) in results { XCTAssertEqual(text, String(index) + "\n") }
    }

    func testObservationsFollowTheActiveColumnAndRestoredPage() throws {
        let job = EngineJob(project: .memory([:]))
        let point = SourcePoint(file: "main.tex", line: 1, column: 1)
        var page = try ParagraphLayout.bundled()
        try page.consume(.columnWidth(120 * 65536))
        job.pageProbe = page
        XCTAssertEqual(job.probedColumnShipouts, 0)
        XCTAssertNil(job.probedFirstMedia)
        try job.pageProbe!.consume(.text("A", point))
        try job.pageProbe!.consume(.pageBreak)
        XCTAssertEqual(job.probedColumnShipouts, 1)
        XCTAssertNil(job.probedFirstMedia)
        let left = job.pageProbe
        try job.pageProbe!.consume(.text("B", point))
        try job.pageProbe!.consume(.pageBreak)
        XCTAssertEqual(job.probedColumnShipouts, 2)
        let media = try XCTUnwrap(job.probedFirstMedia)
        XCTAssertGreaterThan(media.width, 0)
        XCTAssertGreaterThan(media.height, 0)
        XCTAssertEqual(job.probedFloatQueues, FloatQueueOccupancy())
        job.pageProbe = left
        XCTAssertEqual(job.probedColumnShipouts, 1)
        XCTAssertNil(job.probedFirstMedia)
        XCTAssertEqual(page.columnShipouts, 0)

        let limits = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
            topLimit: 150 * 65536, bottomLimit: 0, floatPageMinimum: 0, topRatio: 65536)
        let float = FloatPlacement(type: 1, spanning: false, options: "t", boxWidth: nil, register: nil,
            pageSkips: .init(), floatSep: .init(), textSep: .init(), inTextSep: .init(),
            nextColumn: limits, minimumText: 0, minimumTextRatio: 0)
        try job.pageProbe!.consume(.floatColumnLimits(limits))
        try job.pageProbe!.consume(.beginFloat(float, point))
        XCTAssertEqual(job.probedColumnShipouts, 1)
        try job.pageProbe!.consume(.text("F", point))
        try job.pageProbe!.consume(.endFloat(noBreak: false))
        XCTAssertEqual(job.probedFloatQueues, FloatQueueOccupancy(top: true))
        try job.pageProbe!.consume(.beginColumnHeading(point))
        XCTAssertEqual(job.probedColumnShipouts, 1)
        XCTAssertEqual(job.probedFloatQueues, FloatQueueOccupancy(top: true))
        job.pageProbe = left
        XCTAssertEqual(job.probedFloatQueues, FloatQueueOccupancy())
    }

    func testPageProbeIsDetachedOnlyDuringConsumptionAndRestoredOnError() throws {
        let job = EngineJob(project: .memory([:]))
        try job.advanceLayoutProbe()
        let point = SourcePoint(file: "main.tex", line: 1, column: 1)
        let snapshot = try XCTUnwrap(job.pageProbe)
        let originalDepth = snapshot.currentPreviousDepth
        XCTAssertNotEqual(originalDepth, 123)
        var calls = 0
        job.pageProbe?.observeBoxPacking = { [weak job] _ in
            guard let job else { return XCTFail("Missing engine") }
            calls += 1
            XCTAssertNil(job.pageProbe)
            // A nested measurement can temporarily install its own layout.
            job.pageProbe = snapshot
            XCTAssertEqual(job.pageProbe?.currentPreviousDepth, originalDepth)
            // Leave the temporary layout installed. Returning from the
            // callback must still restore the suspended builder.
        }
        job.events = [.setPreviousDepth(123, point), .completedNaturalBoxPack,
                      // Even a failing table close reports packing from defer.
                      // The callback installs a temporary layout on this throw.
                      .endTabular(point), .completedNaturalBoxPack]
        XCTAssertThrowsError(try job.advanceLayoutProbe()) {
            XCTAssertTrue(String(describing: $0).contains("Closing an unopened tabular"))
        }
        XCTAssertEqual(job.pageProbeIndex, 2)
        XCTAssertEqual(job.pageProbe?.currentPreviousDepth, 123)
        XCTAssertEqual(calls, 2)
        job.events[2] = .setPreviousDepth(456, point)
        try job.advanceLayoutProbe()
        XCTAssertEqual(job.pageProbeIndex, 4)
        XCTAssertEqual(job.pageProbe?.currentPreviousDepth, 456)
        XCTAssertEqual(snapshot.currentPreviousDepth, originalDepth)
        XCTAssertEqual(calls, 3)
    }

    // Swift workers have a smaller stack than the main thread. Exercise
    // recursive text events, box packing, paragraph ends and physical output.
    func testDetachedLayoutKeepsBoxesMathAndParagraphsAcrossPages() async throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \noindent Alpha \hbox{box} $a+b$.\par
        \noindent Beta.\newpage
        \noindent Gamma \hbox{word}.\par
        \end{document}
        """#
        let worker = Task.detached {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        }
        let other = try await MainActor.run {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        }
        let result = try await worker.value
        XCTAssertEqual(result.document.pages.count, 2)
        XCTAssertTrue(result.document.pages.allSatisfy { !$0.runs.isEmpty })
        XCTAssertEqual(try Baren.json(result.document), try Baren.json(other.document))
        XCTAssertEqual(result.auxiliary.files, other.auxiliary.files)
    }

    func testDetachedColumnsKeepDelayedWritesInShipoutOrder() async throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}\twocolumn
        \immediate\openout0=columns.txt
        \noindent A\write0{A-\thepage}\newpage
        \noindent B\write0{B-\thepage}\newpage
        \noindent C\write0{C-\thepage}\par
        \end{document}
        """#
        let worker = Task.detached {
            try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        }
        let result = try await worker.value
        XCTAssertEqual(result.document.pages.count, 2)
        XCTAssertEqual(result.auxiliary.files["columns.txt"], "A-1\nB-1\nC-2\n")
    }

    func testCancellingOneJobDoesNotChangeAnotherOrItsRetry() throws {
        let wrote = expectation(description: "First job wrote its partial file")
        let stopped = expectation(description: "First job stopped")
        let resume = DispatchSemaphore(value: 0)
        let cancelled = Task.detached {
            defer { stopped.fulfill() }
            let source = #"\immediate\openout0=same.txt \immediate\write0{partial}\def\longwork{\relax\longwork}\longwork"#
            do {
                _ = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source]) { event in
                    if case .wroteVirtualFile("same.txt") = event {
                        wrote.fulfill()
                        XCTAssertEqual(resume.wait(timeout: .now() + 10), .success)
                    }
                }
                XCTFail("Cancelled job completed")
            } catch is CancellationError {
                // Expected once the second job has written the same path.
            } catch {
                XCTFail("Unexpected error before cancellation: \(error)")
            }
        }

        // Run the observer on the test thread. The first job can be paused
        // in a synchronous callback even with just one cooperative worker.
        let source = #"\immediate\openout0=same.txt \immediate\write0{complete}\immediate\closeout0 Ok"#
        let completed: CompilationOutput
        do {
            defer {
                // Also release the first job if the observer exits early.
                cancelled.cancel()
                resume.signal()
                wait(for: [stopped], timeout: 10)
            }
            wait(for: [wrote], timeout: 10)
            completed = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source]) { event in
                if case .wroteVirtualFile("same.txt") = event {
                    cancelled.cancel()
                    resume.signal()
                }
            }
        }
        let retry = try Baren.compileProject(entry:"main.tex",files:["main.tex":source])
        XCTAssertEqual(completed.auxiliary.files, ["same.txt":"complete\n"])
        XCTAssertEqual(completed.auxiliary.files, retry.auxiliary.files)
        XCTAssertEqual(try Baren.json(completed.document), try Baren.json(retry.document))
    }
}
