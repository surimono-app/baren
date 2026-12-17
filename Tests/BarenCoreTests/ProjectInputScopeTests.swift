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

    func testExplDirectoryCanFallThroughToAnInputPath() throws {
        try withInputs { root, _ in
            let direct = root.appendingPathComponent("entry.cfg")
            let nested = root.appendingPathComponent("nested")
            try FileManager.default.createDirectory(at: direct, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            try Data(#"\typeout{READ:nested}"#.utf8).write(to: nested.appendingPathComponent("entry.cfg"))
            let source = #"""
            \documentclass{baren}
            \makeatletter\def\input@path{{nested/}}\makeatother
            \ExplSyntaxOn
            \typeout{NAME:\file_full_name:n{entry.cfg};}
            \file_if_exist:nTF{entry.cfg}{\file_input:n{entry.cfg}}{\wrong}
            \ExplSyntaxOff
            \begin{document}X\end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let disk = try Baren.compileProject(entry: "main.tex", root: root, engineProfile: profile)
                XCTAssertEqual(disk.document.messages, ["NAME:nested/entry.cfg;", "READ:nested"])
                XCTAssertEqual(disk.document.inputs, ["main.tex", "nested/entry.cfg"])
                let saved = try Baren.portableProject(entry: "main.tex", root: root, engineProfile: profile)
                XCTAssertNil(saved.files["entry.cfg"])
                let replay = try Baren.compileProject(entry: saved.entry, files: saved.files, engineProfile: profile)
                XCTAssertEqual(try Baren.json(disk.document), try Baren.json(replay.document))
            }
        }
    }

    func testExplDirectoryLookupRevalidatesPreferredNamesAndMisses() throws {
        try withInputs { root, _ in
            let preferred = root.appendingPathComponent("entry.tex")
            let empty = root.appendingPathComponent("absent.tex")
            try FileManager.default.createDirectory(at: preferred, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            try Data("raw".utf8).write(to: root.appendingPathComponent("entry"))
            let source = #"""
            \documentclass{baren}
            \ExplSyntaxOn
            \typeout{NAME:\file_full_name:n{entry};}
            \file_if_exist:nTF{entry}{\typeout{HIT}}{\wrong}
            \file_if_exist:nTF{absent}{\typeout{NOW}}{\typeout{MISS}}
            \ExplSyntaxOff
            \begin{document}X\end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            var cache = BarenCompilationCache()
            func messages() throws -> [String] {
                try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX).document.messages
            }
            XCTAssertEqual(try messages(), ["NAME:entry;", "HIT", "MISS"])
            _ = try messages()
            XCTAssertTrue(cache.reusedLastCompilation)
            try FileManager.default.removeItem(at: preferred)
            try Data("preferred".utf8).write(to: preferred)
            XCTAssertEqual(try messages(), ["NAME:entry.tex;", "HIT", "MISS"])
            XCTAssertFalse(cache.reusedLastCompilation)
            try FileManager.default.removeItem(at: empty)
            try Data("present".utf8).write(to: empty)
            XCTAssertEqual(try messages(), ["NAME:entry.tex;", "HIT", "NOW"])
            XCTAssertFalse(cache.reusedLastCompilation)
        }
    }

    func testExplDirectoryLookupKeepsProjectOnlyScopeAndDistributionOrigin() throws {
        try withInputs { root, tree in
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent("shared.tex"), withIntermediateDirectories: true)
            let source = #"""
            \documentclass{baren}
            \ExplSyntaxOn
            \file_if_exist:nTF{./shared.tex}{\wrong}{\typeout{LOCAL:absent}}
            \file_if_exist:nTF{shared.tex}{\typeout{DIST:\file_full_name:n{shared.tex};}}{\wrong}
            \ExplSyntaxOff
            \begin{document}X\end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let saved = try Baren.portableProject(entry: "main.tex", root: root, texmf: tree, engineProfile: .dvi)
            XCTAssertEqual(saved.distributionFiles, ["shared.tex"])
            let replay = try Baren.compileProject(entry: saved.entry, files: saved.files, byteFiles: saved.byteFiles ?? [:],
                origins: saved.origins, distributionFiles: saved.distributionFiles ?? [], engineProfile: .dvi)
            XCTAssertEqual(replay.document.messages, ["LOCAL:absent", "DIST:shared.tex;"])
        }
    }

    func testExplDirectoryLookupDoesNotRelaxPrimitivesOrAliases() throws {
        try withInputs { root, tree in
            let folder = root.appendingPathComponent("entry.tex")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"\typeout{RAW}"#.utf8).write(to: root.appendingPathComponent("entry"))
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: folder)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: tree)
            func rejects(_ command: String, _ reason: String = "regular file", profile: BarenEngineProfile = .pdfTeX) throws {
                let source = #"\documentclass{baren}\ExplSyntaxOn "# + command
                    + #"\ExplSyntaxOff\begin{document}X\end{document}"#
                try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", root: root, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
            try rejects(#"\file_if_exist:nTF{link}{}{}"#)
            try rejects(#"\file_if_exist:nTF{escape}{}{}"#, "outside project")
            try rejects(#"\file_if_exist:nTF{entry}{}{}"#, profile: .standard)
            // A lookup is not an authorization to relax a later primitive read.
            try rejects(#"\tex_input:D{entry}"#)
            try rejects(#"\typeout{SIZE:\pdffilesize{entry}}"#)
            try rejects(#"\file_input:n{entry}"#)
        }
    }

    func testConditionalDirectoryIsNotAnInputFile() throws {
        try withInputs { root, _ in
            let main = root.appendingPathComponent("main.tex")
            let directory = root.appendingPathComponent("selected ")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(#"\typeout{READ:inner}"#.utf8).write(to: directory.appendingPathComponent("selected .tex"))
            let source = #"""
            \documentclass{baren}\makeatletter
            \def\leaf{selected }\def\input@path{{\leaf/}}
            \InputIfFileExists{\leaf}{\typeout{HIT:\@filef@und;}}{\wrong}
            \makeatother\begin{document}X\end{document}
            """#
            try Data(source.utf8).write(to: main)
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let native = try Baren.compileProject(entry: "main.tex", root: root, engineProfile: profile)
                XCTAssertEqual(native.document.inputs, ["main.tex", "selected /selected .tex"])
                XCTAssertEqual(native.document.messages, [#"HIT:"selected /selected .tex" ;"#, "READ:inner"])
                let saved = try Baren.portableProject(entry: "main.tex", root: root, engineProfile: profile)
                XCTAssertNil(saved.files["selected "])
                let replay = try Baren.compileProject(entry: saved.entry, files: saved.files, engineProfile: profile)
                XCTAssertEqual(try Baren.json(native.document), try Baren.json(replay.document))
            }
        }
    }

    func testConditionalDirectoryOnPreferredSuffixDoesNotMaskRawFile() throws {
        try withInputs { root, _ in
            let folder = root.appendingPathComponent("leaf.tex")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"\typeout{READ:raw}"#.utf8).write(to: root.appendingPathComponent("leaf"))
            let source = #"\documentclass{baren}\InputIfFileExists{leaf}{}{\wrong}\begin{document}X\end{document}"#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            var cache = BarenCompilationCache()
            let first = try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
            XCTAssertEqual(first.document.messages, ["READ:raw"])
            // Directory contents are not inputs and must not disable reuse.
            try Data("Unrelated".utf8).write(to: folder.appendingPathComponent("unused.tex"))
            let unchanged = try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
            XCTAssertTrue(cache.reusedLastCompilation)
            XCTAssertEqual(try Baren.json(unchanged.document), try Baren.json(first.document))
            XCTAssertEqual(unchanged.auxiliary.files, first.auxiliary.files)

            try Data(#"\typeout{READ:now}"#.utf8).write(to: root.appendingPathComponent("leaf"))
            let changed = try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertEqual(changed.document.messages, ["READ:now"])
            _ = try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
            XCTAssertTrue(cache.reusedLastCompilation)
            try FileManager.default.removeItem(at: folder)
            try Data(#"\typeout{READ:preferred}"#.utf8).write(to: folder)
            let next = try cache.compileProject(entry: "main.tex", root: root, engineProfile: .pdfTeX)
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertEqual(next.document.messages, ["READ:preferred"])
        }
    }

    func testConditionalDirectoryCacheStillChecksDistributionAndAliases() throws {
        try withInputs { root, tree in
            let folder = root.appendingPathComponent("shared.tex")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let source = #"""
            \documentclass{baren}\begin{document}
            \IfFileExists{./shared.tex}{\wrong}{\typeout{LOCAL:absent}}
            \InputIfFileExists{shared.tex}{\typeout{TREE:found}}{\wrong}
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            var cache = BarenCompilationCache()
            func compile() throws -> CompilationOutput {
                try cache.compileProject(entry: "main.tex", root: root, texmf: tree, engineProfile: .dvi)
            }
            let first = try compile()
            XCTAssertEqual(first.document.messages, ["LOCAL:absent", "TREE:found"])
            _ = try compile()
            XCTAssertTrue(cache.reusedLastCompilation)
            try Data("Replacement\n".utf8).write(to: tree.appendingPathComponent("tex/latex/scopetest/shared.tex"))
            let changed = try compile()
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertNotEqual(try Baren.json(changed.document), try Baren.json(first.document))
            try FileManager.default.removeItem(at: folder)
            try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: tree)
            XCTAssertThrowsError(try compile()) {
                XCTAssertTrue(String(describing: $0).contains("outside project"))
            }
        }
    }

    func testConditionalDirectoryCacheNeverRelaxesAnOrdinaryRead() throws {
        let check = #"\IfFileExists{shared.tex}{}{}"#
        let stream = #"\openin1=shared.tex \closein1"#
        for commands in [check + stream, stream + check] {
            for distributed in [false, true] {
                try withInputs { root, tree in
                    let source = #"\documentclass{baren}"# + commands + #"\begin{document}X\end{document}"#
                    try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
                    var cache = BarenCompilationCache()
                    func compile() throws -> CompilationOutput {
                        try cache.compileProject(entry: "main.tex", root: root,
                            texmf: distributed ? tree : nil, engineProfile: .pdfTeX)
                    }
                    _ = try compile()
                    _ = try compile()
                    XCTAssertTrue(cache.reusedLastCompilation)
                    // A file probe can continue past this directory; openin must not.
                    try FileManager.default.createDirectory(
                        at: root.appendingPathComponent("shared.tex"), withIntermediateDirectories: true)
                    XCTAssertThrowsError(try compile()) {
                        XCTAssertTrue(String(describing: $0).contains("regular file"))
                    }
                }
            }
        }
    }

    func testConditionalDirectoryDoesNotChangeDistributionScope() throws {
        try withInputs { root, tree in
            try FileManager.default.createDirectory(at: root.appendingPathComponent("shared.tex"), withIntermediateDirectories: true)
            let source = #"""
            \documentclass{baren}\begin{document}
            \IfFileExists{./shared.tex}{\wrong}{\typeout{LOCAL:absent}}
            \InputIfFileExists{shared.tex}{\typeout{TREE:found}}{\wrong}
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let saved = try Baren.portableProject(entry: "main.tex", root: root, texmf: tree, engineProfile: .dvi)
            XCTAssertEqual(saved.distributionFiles, ["shared.tex"])
            let replay = try Baren.compileProject(entry: saved.entry, files: saved.files, byteFiles: saved.byteFiles ?? [:],
                origins: saved.origins, distributionFiles: saved.distributionFiles ?? [], engineProfile: .dvi)
            XCTAssertEqual(replay.document.messages, ["LOCAL:absent", "TREE:found"])
        }
    }

    func testConditionalDirectoryMissDoesNotSwallowReadErrors() throws {
        try withInputs { root, tree in
            let folder = root.appendingPathComponent("folder")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("escape"), withDestinationURL: tree)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: folder)
            try Data(repeating: 65, count: ProjectInputs.fileLimit + 1).write(to: root.appendingPathComponent("large"))
            let main = root.appendingPathComponent("main.tex")
            for (request, reason) in [("escape", "outside project"), ("link", "regular file"), ("large", "regular file")] {
                let source = #"\documentclass{baren}\IfFileExists{"# + request + #"}{}{}\begin{document}X\end{document}"#
                try Data(source.utf8).write(to: main)
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", root: root, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
            let inputs = try ProjectInputs.sources(root: root, texmf: nil, engineProfile: .dvi)
            XCTAssertThrowsError(try inputs.readIfPresent("folder"))
            try Data(#"\documentclass{baren}\IfFileExists{folder}{}{}\begin{document}X\end{document}"#.utf8).write(to: main)
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", root: root, engineProfile: .standard))
        }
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

    func testDiagnosticPacketKeepsExplicitDefaultsAndDistinctLocalQueries() throws {
        try withInputs { project, _ in
            let source = #"\InputIfFileExists{piece.tex}{}{}\InputIfFileExists{./piece.tex}{}{}\stopHere"#
            try Data(source.utf8).write(to: project.appendingPathComponent("main.tex"))
            try Data("%\n".utf8).write(to: project.appendingPathComponent("piece.tex"))
            let layout = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                marginsMM: .init(top: 9.1, right: 10.2, bottom: 11.3, left: 12.4), textScalePercent: 137)
            let (record, diagnostic) = try StoppedProject.capture(entry: "main.tex", root: project, readerLayout: layout)
            XCTAssertTrue(diagnostic.contains("stopHere"), diagnostic)
            let data = try JSONEncoder().encode(record)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let packet = try XCTUnwrap(object["project"] as? [String: Any])
            XCTAssertEqual(packet["distributionFiles"] as? [String], [])
            XCTAssertEqual(packet["byteFiles"] as? [String: String], [:])
            XCTAssertNil(packet["stockTimesMetric"])
            XCTAssertNil(packet["fileTimes"])
            let copy = try JSONDecoder().decode(StoppedProject.self, from: data)
            XCTAssertTrue(copy.found.contains("piece.tex"))
            XCTAssertTrue(copy.found.contains("./piece.tex"))
            XCTAssertEqual(copy.project.files, ["main.tex": source, "piece.tex": "%\n"])
            XCTAssertEqual(copy.project.distributionFiles, [])
            XCTAssertEqual(copy.project.byteFiles, [:])
            XCTAssertNil(copy.project.fileTimes)
            XCTAssertNil(copy.project.stockTimesMetric)
            XCTAssertEqual(copy.project.engineProfile, .standard)
            XCTAssertEqual(copy.project.fontProfile, .bundled)
            XCTAssertEqual(copy.project.maxPasses, 5)
            XCTAssertEqual(copy.project.generateBibliography, false)
            XCTAssertEqual(copy.project.generateIndex, false)
            XCTAssertEqual(copy.project.readerLayout, layout)
            XCTAssertEqual(try copy.replay(), diagnostic)
        }
    }

    func testDiagnosticReplayRegeneratesAuxAndKeepsOneTimeForBothSpellings() throws {
        try withInputs { project, _ in
            let source = #"""
            \documentclass{baren}\makeatletter\def\saved{0}
            \begin{document}
            \typeout{STAMP:\pdffilemoddate{./piece.bin}/\pdffilemoddate{piece.bin}}
            \noindent X\ifnum\saved=0\relax
              \immediate\write\@auxout{\string\gdef\string\saved{1}}
            \else\secondPassStop\fi
            \end{document}
            """#
            try Data(source.utf8).write(to: project.appendingPathComponent("main.tex"))
            let asset = project.appendingPathComponent("piece.bin"), raw = Data([0x00, 0xff, 0x01])
            try raw.write(to: asset)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_609_459_200)],
                                                  ofItemAtPath: asset.path)
            let (record, diagnostic) = try StoppedProject.capture(entry: "main.tex", root: project)
            XCTAssertTrue(diagnostic.contains("secondPassStop"), diagnostic)
            XCTAssertEqual(record.project.files, ["main.tex": source])
            XCTAssertEqual(record.project.byteFiles, ["piece.bin": raw])
            let times = try XCTUnwrap(record.project.fileTimes)
            XCTAssertEqual(times.count, 1)
            XCTAssertEqual(times["piece.bin"]?.seconds, 1_609_459_200)
            XCTAssertEqual(times["piece.bin"], BarenFileTime.disk(1_609_459_200))
            XCTAssertTrue(record.found.contains("./piece.bin"))
            XCTAssertTrue(record.found.contains("piece.bin"))
            XCTAssertTrue(record.missing.contains("main.aux"))
            try FileManager.default.removeItem(at: asset)
            let copy = try JSONDecoder().decode(StoppedProject.self, from: JSONEncoder().encode(record))
            XCTAssertEqual(copy.project.fileTimes, times)
            XCTAssertEqual(try copy.replay(), diagnostic)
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
