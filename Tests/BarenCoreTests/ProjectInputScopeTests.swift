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
