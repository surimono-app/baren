import Foundation
import XCTest
@testable import BarenCore

final class ProjectInputScopeTests: XCTestCase {
    private func withInputs(_ body: (URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let project = root.appendingPathComponent("project"), tree = root.appendingPathComponent("tree")
        let package = tree.appendingPathComponent("tex/latex/scopetest")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("Distributed\n".utf8).write(to: package.appendingPathComponent("shared.tex"))
        try body(project, tree)
    }

    private let source = #"""
    \documentclass{baren}
    \IfFileExists{shared.tex}{\typeout{SCOPE:system-present}}{\typeout{SCOPE:system-absent}}
    \IfFileExists{./shared.tex}{\typeout{SCOPE:local-present}}{\typeout{SCOPE:local-absent}}
    \openin1=./shared.tex \ifeof1\typeout{SCOPE:stream-absent}\else\typeout{SCOPE:stream-present}\fi\closein1
    \begin{filecontents*}[nosearch]{shared.tex}
    Generated
    \end{filecontents*}
    \begin{document}\input{./shared.tex}\end{document}
    """#

    func testStoppedProjectReplaysOnlyObservedInputsAndPreservesScopes() throws {
        try withInputs { project, tree in
            let source = #"\InputIfFileExists{shared.tex}{}{}\InputIfFileExists{./shared.tex}{\wrong}{\expectedStop}"#
            try Data(source.utf8).write(to: project.appendingPathComponent("main.tex"))
            // Unread attachments exceed the portable budget as a whole.
            let attachment = Data(repeating: 0x41, count: ProjectInputs.fileLimit)
            for n in 0..<9 { try attachment.write(to: project.appendingPathComponent("figure-\(n).dat")) }
            let (record, diagnostic) = try StoppedProject.capture(entry: "main.tex", root: project, texmf: tree,
                maxPasses: 2, fontProfile: .computerModern, engineProfile: .dvi, latexEngine: .latex)
            XCTAssertTrue(diagnostic.contains("expectedStop"), diagnostic)
            XCTAssertTrue(record.found.contains("shared.tex"))
            XCTAssertTrue(record.missing.contains("./shared.tex"))
            XCTAssertEqual(record.project.distributionFiles, ["shared.tex"])
            XCTAssertEqual(record.project.origins["shared.tex"], "texmf-dist/tex/latex/scopetest/shared.tex")
            XCTAssertEqual(record.project.files, ["main.tex": source, "shared.tex": "Distributed\n"])
            XCTAssertEqual(record.project.maxPasses, 2)
            XCTAssertEqual(record.project.latexEngine, .latex)
            let json = try JSONEncoder().encode(record)
            let decoded = try JSONDecoder().decode(StoppedProject.self, from: json)
            XCTAssertEqual(try decoded.replay(), diagnostic)
            let incomplete = StoppedProject(project: decoded.project, found: decoded.found, missing: [], timeoutMilliseconds: nil)
            XCTAssertThrowsError(try incomplete.replay()) {
                XCTAssertTrue(String(describing: $0).contains("lookups differ"))
            }
        }
    }

    func testStoppedProjectRetainsRawBytesAndDoesNotPublishSuccessfulJobs() throws {
        try withInputs { project, _ in
            let main = project.appendingPathComponent("main.tex")
            let bytes = Data([0x25, 0xff, 0x0a] + Array(#"\undefinedStop"#.utf8))
            try bytes.write(to: main)
            let (record, diagnostic) = try StoppedProject.capture(entry: "main.tex", root: project)
            XCTAssertEqual(record.project.byteFiles?["main.tex"], bytes)
            XCTAssertEqual(try record.replay(), diagnostic)
            let success = PortableProject(entry: "main.tex", files: ["main.tex": "Hello"], origins: [:])
            let changed = StoppedProject(project: success, found: record.found, missing: record.missing, timeoutMilliseconds: nil)
            XCTAssertThrowsError(try changed.replay()) {
                XCTAssertTrue(String(describing: $0).contains("requires a stopped compilation"))
            }
            try Data("Hello".utf8).write(to: main)
            XCTAssertThrowsError(try StoppedProject.capture(entry: "main.tex", root: project))
        }
    }

    func testStoppedProjectRefusesUnreadableInputsAndUnstableTraces() throws {
        try withInputs { project, _ in
            try Data(#"\input{large.tex}"#.utf8).write(to: project.appendingPathComponent("main.tex"))
            try Data(repeating: 65, count: ProjectInputs.fileLimit + 1).write(to: project.appendingPathComponent("large.tex"))
            XCTAssertThrowsError(try StoppedProject.capture(entry: "main.tex", root: project)) {
                XCTAssertTrue(String(describing: $0).contains("Cannot capture a stable input trace"))
            }
            let reads = InputDependencies()
            reads.record("\u{e9}.tex", nil)
            reads.record("e\u{301}.tex", nil)
            XCTAssertFalse(reads.cacheable)
        }
    }

    func testExplicitCurrentDirectoryDoesNotFallBackToTheDistribution() throws {
        try withInputs { root, tree in
            let project = try ProjectInputs.sources(root: root, texmf: tree)
            XCTAssertEqual(try project.readIfPresent("shared.tex")?.origin, "texmf-dist/tex/latex/scopetest/shared.tex")
            XCTAssertNil(try project.readIfPresent("./shared.tex"))
            try Data("Local\n".utf8).write(to: root.appendingPathComponent("shared.tex"))
            XCTAssertEqual(try project.read("./shared.tex").text, "Local\n")
            XCTAssertFalse(try XCTUnwrap(project.readIfPresent("./shared.tex")).isDistribution)
        }
    }

    func testNoSearchOverridesOnlyTheGeneratedVirtualFile() throws {
        try withInputs { root, tree in
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let output = try Baren.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertEqual(output.auxiliary.files["shared.tex"], "Generated\n")
            XCTAssertTrue(output.document.messages.contains("SCOPE:system-present"))
            XCTAssertTrue(output.document.messages.contains("SCOPE:local-absent"))
            XCTAssertTrue(output.document.messages.contains("SCOPE:stream-absent"))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("shared.tex").path))
            XCTAssertEqual(try String(contentsOf: tree.appendingPathComponent("tex/latex/scopetest/shared.tex"), encoding: .utf8), "Distributed\n")
        }
    }

    func testExplicitCurrentDirectoryIncludeKeepsItsLookupScopeAndCanonicalAuxKey() throws {
        try withInputs { root, tree in
            let source = #"\documentclass{baren}\begin{document}Before \pageref{local}\include{./shared}After\end{document}"#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let missing = try Baren.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertFalse(missing.document.inputs.contains("shared.tex"))
            XCTAssertEqual(missing.auxiliary.status, .stable)
            XCTAssertNotNil(missing.auxiliary.files["shared.aux"])
            XCTAssertNil(missing.auxiliary.files["./shared.aux"])
            XCTAssertTrue(try XCTUnwrap(missing.auxiliary.files["main.aux"]).contains(#"\@input{./shared.aux}"#))
            try Data(#"Local\label{local}"#.utf8).write(to: root.appendingPathComponent("shared.tex"))
            let present = try Baren.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertTrue(present.document.inputs.contains("shared.tex"))
            XCTAssertEqual(present.auxiliary.status, .stable)
            XCTAssertEqual(present.auxiliary.passes, 2)
            XCTAssertTrue(try XCTUnwrap(present.auxiliary.files["shared.aux"]).contains(#"\@setckpt{./shared}"#))
        }
    }

    func testPortableProjectPreservesSearchScopesAfterDistributionWasRead() throws {
        try withInputs { root, tree in
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let native = try Baren.compileProject(entry: "main.tex", root: root, texmf: tree)
            let portable = try Baren.portableProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertEqual(portable.distributionFiles, ["shared.tex"])
            XCTAssertEqual(portable.files["shared.tex"], "Distributed\n")
            let copied = try Baren.compileProject(entry: portable.entry, files: portable.files,
                byteFiles: portable.byteFiles ?? [:], origins: portable.origins,
                distributionFiles: portable.distributionFiles ?? [])
            XCTAssertEqual(try Baren.json(copied.document), try Baren.json(native.document))
            XCTAssertEqual(copied.auxiliary.files, native.auxiliary.files)
        }
    }

    func testPortableOriginLabelsDoNotDetermineTheSearchScope() throws {
        let files = ["texmf-dist/local.tex": "Local\n"]
        for origin in ["texmf-dist/local.tex", "texmf-dist/" + String(repeating: "a", count: 1024),
                       "/old-host/../local.tex"] {
            let project = try ProjectInputs(files: files, origins: ["texmf-dist/local.tex": origin])
            let input = try XCTUnwrap(project.readIfPresent("./texmf-dist/local.tex"))
            XCTAssertEqual(try input.text, "Local\n")
            XCTAssertEqual(input.origin, origin)
            XCTAssertFalse(input.isDistribution)
        }
        let anonymousDistribution = try ProjectInputs(files: ["shared.tex": "Remote\n"], distributionFiles: ["shared.tex"])
        XCTAssertNil(try anonymousDistribution.readIfPresent("./shared.tex"))
        XCTAssertEqual(try anonymousDistribution.read("shared.tex").text, "Remote\n")
    }

    func testOldPortableProjectsKeepAllTheirFilesLocal() throws {
        let encoded = Data(#"{"entry":"main.tex","files":{"main.tex":"Done","shared.tex":"Local"},"origins":{"shared.tex":"texmf-dist/tex/shared.tex"}}"#.utf8)
        let portable = try JSONDecoder().decode(PortableProject.self, from: encoded)
        XCTAssertNil(portable.distributionFiles)
        let project = try ProjectInputs(files: portable.files, origins: portable.origins)
        XCTAssertEqual(try project.read("./shared.tex").text, "Local")
    }

    func testInvalidPortableDistributionEntriesAreRejected() throws {
        for names in [["missing.tex"], ["main.tex", "./main.tex"], ["../main.tex"]] {
            XCTAssertThrowsError(try ProjectInputs(files: ["main.tex": "Done"], distributionFiles: names))
        }
    }

    func testCacheTracksMissingLocalLookupsSeparatelyFromPresentDistributionFiles() throws {
        try withInputs { root, tree in
            let source = #"\documentclass{baren}\IfFileExists{shared.tex}{}{}\IfFileExists{./shared.tex}{\def\answer{Local}}{\def\answer{Missing}}\begin{document}\answer\end{document}"#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            var cache = BarenCompilationCache()
            let missing = try cache.compileProject(entry: "main.tex", root: root, texmf: tree)
            _ = try cache.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertTrue(cache.reusedLastCompilation)
            let local = root.appendingPathComponent("shared.tex")
            try Data("Distributed\n".utf8).write(to: local)
            let present = try cache.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertNotEqual(try Baren.json(missing.document), try Baren.json(present.document))
            try FileManager.default.removeItem(at: local)
            let restored = try cache.compileProject(entry: "main.tex", root: root, texmf: tree)
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertEqual(try Baren.json(restored.document), try Baren.json(missing.document))
        }
    }
}
