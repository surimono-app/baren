import Foundation
import XCTest
@testable import BarenCore

final class UnicodeFilenameTests: XCTestCase {
    private func readFirst(_ stem: String, body: String, extra: [String: String] = [:],
                           format: XeCharacterFormat? = .latex) throws -> [String] {
        var inputs = extra
        let entry = stem + ".tex"
        inputs[entry] = #"""
        \documentclass{baren}
        \endlinechar=-1\relax
        \def\first#1#2\stop{\message{code=\number`#1}}
        \#(body)
        \begin{document}X\end{document}
        """#
        let job = EngineJob(project: try ProjectInputs(files: inputs), fontProfile: .computerModern,
                            outputProduct: .events, xeInput: format == nil ? nil : XeTeXInputSession(),
                            xeCharacterFormat: format ?? .latex)
        return try job.run(entry).messages
    }

    func testXeJobNameConsumesAScalarAtATime() throws {
        let probe = #"\expandafter\first\jobname\stop"#
        for format in [XeCharacterFormat.plain, .latex] {
            for stem in ["é", "日本", "𐐀", "a.b", "e\u{301}"] {
                let expected = "code=\(stem.unicodeScalars.first!.value)"
                XCTAssertEqual(try readFirst(stem, body: probe, format: format), [expected])
            }
        }
        XCTAssertEqual(try readFirst("é", body: probe, format: nil), ["code=195"])
    }

    func testXeFileParsingAndLookupKeepScalarTokens() throws {
        let body = #"""
        \ExplSyntaxOn
        \file_parse_full_name:nNNN{日/𐐀.tex}\l_tmpa_str\l_tmpb_str\l_tmpc_str
        \expandafter\first\l_tmpa_str\stop
        \expandafter\first\l_tmpb_str\stop
        \edef\found{\file_full_name:n{é}}
        \expandafter\first\found\stop
        \file_input:n{é.tex}
        \ExplSyntaxOff
        """#
        let extra = ["é.tex": #"\ExplSyntaxOn\expandafter\first\g_file_curr_name_str\stop\ExplSyntaxOff"#]
        XCTAssertEqual(try readFirst("main", body: body, extra: extra),
                       ["code=26085", "code=66560", "code=233", "code=233"])
    }

    private let composed = "caf\u{e9}.txt"
    private let decomposed = "cafe\u{301}.txt"

    func testEquivalentSpellingCannotTruncateAnEarlierOutput() throws {
        let job = EngineJob(project: .memory([:]))
        try job.performFileOperation(.open(3, composed))
        try job.appendOutput("preserved\n", to: composed)
        try job.performFileOperation(.close(3))
        let count = job.io.byteCount
        XCTAssertThrowsError(try job.performFileOperation(.open(3, decomposed))) { error in
            XCTAssertTrue(String(describing: error).contains("Canonically equivalent Unicode filenames are unsupported"))
        }
        XCTAssertEqual(job.io.files[composed], "preserved\n")
        XCTAssertEqual(job.io.byteCount, count)
        XCTAssertNil(job.io.writers[3])
    }

    func testExactUnicodeSpellingStillSupportsTruncationAndReadback() throws {
        let job = EngineJob(project: .memory([:]))
        try job.performFileOperation(.open(3, decomposed))
        try job.appendOutput("first\n", to: decomposed)
        try job.performFileOperation(.close(3))
        try job.performFileOperation(.open(4, decomposed))
        try job.appendOutput("second\n", to: decomposed)
        XCTAssertEqual(try job.virtualInput(decomposed)?.text, "second\n")
        XCTAssertEqual(job.io.byteCount, 7)
        XCTAssertTrue(try XCTUnwrap(job.io.files.keys.first).utf8.elementsEqual(decomposed.utf8))
    }

    func testInheritedAndDeclaredInputSpellingsAreCheckedBeforeWriting() throws {
        let inherited = EngineJob(project: .memory([:]))
        inherited.io.inherited[composed] = "inherited"
        XCTAssertThrowsError(try inherited.performFileOperation(.open(2, decomposed)))
        XCTAssertTrue(inherited.io.files.isEmpty)
        XCTAssertEqual(inherited.io.inherited[composed], "inherited")
        let declared = EngineJob(project: .memory([composed: .text("source")]))
        XCTAssertThrowsError(try declared.performFileOperation(.open(2, decomposed)))
        XCTAssertTrue(declared.io.files.isEmpty)
        XCTAssertEqual(try declared.virtualInput(composed)?.text, "source")
    }

    func testMemoryAndPortableInputsDoNotResolveEquivalentKeys() throws {
        for project in [ProjectInputs.memory([composed: .text("source")]),
                        .portable(files: [composed: .text("source")], origins: [:], distributionFiles: [])] {
            XCTAssertEqual(try project.read(composed).text, "source")
            XCTAssertThrowsError(try project.readIfPresent(decomposed))
            let job = EngineJob(project: project)
            XCTAssertThrowsError(try job.virtualSource(decomposed))
        }
    }

    func testGeneratedFilesAreNotAliasedOnInputOrAppend() throws {
        let job = EngineJob(project: .memory([:]))
        try job.appendOutput("source", to: composed)
        XCTAssertThrowsError(try job.virtualSource(decomposed))
        XCTAssertThrowsError(try job.appendOutput("changed", to: decomposed))
        XCTAssertEqual(job.io.files[composed], "source")
        XCTAssertEqual(job.io.byteCount, 6)
    }

    // This oracle relies on Linux directory entries preserving UTF-8 spelling.
    // Apple filesystem normalization is a separate integration check.
    #if os(Linux)
    func testDistributionLookupPreservesFilenameAndDirectorySpelling() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("tex/latex/caf\u{e9}")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("literal".utf8).write(to: folder.appendingPathComponent("caf\u{e9}.tex"))
        try Data("plain".utf8).write(to: folder.appendingPathComponent("plain.tex"))
        let tree = try TeXSourceTree(root: root)
        XCTAssertEqual(try tree.read("caf\u{e9}.tex")?.text, "literal")
        XCTAssertThrowsError(try tree.read("cafe\u{301}.tex"))
        XCTAssertThrowsError(try tree.read("cafe\u{301}/plain.tex"))
        XCTAssertEqual(try tree.read("caf\u{e9}/plain.tex")?.text, "plain")
    }
    #endif
}
