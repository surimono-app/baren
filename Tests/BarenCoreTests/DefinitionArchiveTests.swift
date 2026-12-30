import Foundation
import XCTest
@testable import BarenCore

final class DefinitionArchiveTests: XCTestCase {
    private typealias Archive = FormatProject.Archive

    private func load(_ archive: Archive? = nil,
                      source: String = #"\def\fmtWord{A}\dump"#,
                      body: String = #"\fmtWord"#, metrics: Data? = nil,
                      engine: BarenEngineProfile = .dvi, fonts: BarenFontProfile = .computerModern,
                      implementation: String = "v1", authority: String = "allowed",
                      versions: [String: String] = [:]) throws -> FormatProject {
        let main = #"\documentclass{baren}\newcounter{probe}\begin{document}"# + body + #"\end{document}"#
        return try FormatProject(sources: ["defs.tex"], files: ["defs.tex": source, "main.tex": main],
                                 byteFiles: metrics.map { ["ptmb.tfm": $0] } ?? [:],
                                 fontProfile: fonts, engineProfile: engine,
                                 identity: .init(implementation: implementation, authority: authority, versions: versions),
                                 restoring: archive)
    }

    func testExactRestorationAndReferencePasses() throws {
        let source = #"""
        \font\fmtFace=cmr10\relax
        \long\def\fmtPair start#1/#2;{#2:#1}
        \protected\gdef\fmtProtected{Word}
        \def\fmtNested#1{\def\fmtHelper##1{#1##1}}
        \def\fmtChoice#1{\ifnum#1=0 Zero\else Other\fi}
        \outer\def\fmtOuter{X}
        \dump
        """#
        let body = #"""
        \fmtFace\fmtPair startFirst/Last;\fmtNested{A}\fmtHelper{B}\fmtChoice{0}\fmtOuter
        \edef\viaEdef{\fmtProtected}\def\expected{\fmtProtected}
        \ifx\viaEdef\expected\typeout{protected}\fi
        \ref{target}\newpage\refstepcounter{probe}\label{target}End.
        """#
        let cold = try load(source: source, body: body)
        XCTAssertEqual(cold.disposition, .prepared)
        let archive = try cold.archive()
        let hot = try load(archive, source: source, body: body)
        XCTAssertEqual(hot.disposition, .restored)
        XCTAssertEqual(try hot.archive().contents, archive.contents)
        XCTAssertEqual(try hot.archive().trustedSHA256, archive.trustedSHA256)
        for scale in [nil, 80, 120, 200] as [Int?] {
            let layout = scale.map {
                ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                 marginsMM: .init(top: 10.1, right: 15.2, bottom: 11.3, left: 13.4),
                                 textScalePercent: $0)
            }
            let expected = try cold.compile(entry: "main.tex", readerLayout: layout)
            let actual = try hot.compile(entry: "main.tex", readerLayout: layout)
            XCTAssertEqual(try Baren.json(expected.document), try Baren.json(actual.document))
            XCTAssertEqual(actual.document.messages, ["protected"])
            XCTAssertTrue(actual.document.pages.flatMap(\.runs).map(\.text).joined().contains("Last:FirstABZeroX"))
            XCTAssertEqual(expected.auxiliary.files, actual.auxiliary.files)
            XCTAssertGreaterThan(actual.auxiliary.passes, 1)
            XCTAssertEqual(expected.auxiliary.passes, actual.auxiliary.passes)
            XCTAssertEqual(actual.auxiliary.status, .stable)
        }
    }

    func testDefinitionLocationsSurviveSaving() throws {
        let source = "% header\n\\def\\fmtWord{\\fmtUnknown}\\dump"
        let cold = try load(source: source)
        let hot = try load(cold.archive(), source: source)
        XCTAssertEqual(hot.disposition, .restored)
        func diagnostic(_ project: FormatProject) -> String {
            do { _ = try project.compile(entry: "main.tex"); XCTFail(); return "" }
            catch { return String(describing: error) }
        }
        XCTAssertTrue(diagnostic(hot).contains("defs.tex:2:"))
        XCTAssertEqual(diagnostic(hot), diagnostic(cold))
    }

    func testOnlyUsedInputsInvalidate() throws {
        let a = try load().archive()
        let hot = try load(a, body: #"\fmtWord B"#, metrics: Data([0]), fonts: .bundled,
                           versions: ["other.tex": "2", "ptmb.tfm": "42", "main.tex": "3"])
        XCTAssertEqual(hot.disposition, .restored)
        XCTAssertEqual(try hot.compile(entry: "main.tex").document.pages.flatMap(\.runs).map(\.text).joined(), "AB")
        XCTAssertEqual(try load(a, engine: .pdfTeX).disposition, .rebuilt(.engine))
        XCTAssertEqual(try load(a, implementation: "v2").disposition, .rebuilt(.implementation))
        XCTAssertEqual(try load(a, authority: "changed").disposition, .rebuilt(.authority))
        XCTAssertEqual(try load(a, versions: ["defs.tex": "new"]).disposition, .rebuilt(.source))
        let fresh = try load(a, source: #"\def\fmtWord{B}\dump"#)
        XCTAssertEqual(fresh.disposition, .rebuilt(.source))
        XCTAssertEqual(try fresh.compile(entry: "main.tex").document.pages.flatMap(\.runs).map(\.text).joined(), "B")
        XCTAssertThrowsError(try load(a, source: #"\def\fmtWord{broken}"#))
        XCTAssertThrowsError(try load(a, authority: ""))
        XCTAssertThrowsError(try load(a, versions: ["../defs.tex": "2"]))
    }

    func testFileOrderByteSpellingAndAvailability() throws {
        func make(_ archive: Archive? = nil, _ order: [String], _ files: [String: String]) throws -> FormatProject {
            try FormatProject(sources: order, files: files, fontProfile: .bundled, engineProfile: .dvi,
                              identity: .init(implementation: "v1", authority: "allowed"), restoring: archive)
        }
        let paths = ["a.tex", "b.tex", "end.tex"]
        var files = ["a.tex": "% \u{e9}", "b.tex": "", "end.tex": #"\dump"#]
        let a = try make(nil, paths, files).archive()
        XCTAssertEqual(try make(a, paths, files).disposition, .restored)
        XCTAssertEqual(try make(a, ["b.tex", "a.tex", "end.tex"], files).disposition, .rebuilt(.source))
        files["a.tex"] = "% e\u{301}"
        XCTAssertEqual(try make(a, paths, files).disposition, .rebuilt(.source))
        files["a.tex"] = nil
        XCTAssertThrowsError(try make(a, paths, files))
    }

    func testColdAndWarmPreparationValidateProjectBeforeParsing() throws {
        let archive = try load().archive()
        for candidate in [nil, archive] {
            XCTAssertThrowsError(try FormatProject(sources: ["a.tex", "missing.tex"],
                files: ["a.tex": #"\relax"#], fontProfile: .bundled, engineProfile: .dvi,
                identity: .init(implementation: "v1", authority: "ok"), restoring: candidate)) {
                XCTAssertTrue(String(describing: $0).contains("missing.tex"))
            }
            XCTAssertThrowsError(try FormatProject(sources: ["\u{e9}.tex"],
                files: ["\u{e9}.tex": #"\dump"#], fontProfile: .bundled, engineProfile: .dvi,
                identity: .init(implementation: "v1", authority: "ok", versions: ["e\u{301}.tex": "1"]),
                restoring: candidate)) {
                XCTAssertTrue(String(describing: $0).contains("Canonically equivalent"))
            }
        }
    }

    func testSpellingCategoriesAndBraceDelimiter() throws {
        let source = #"""
        \long\def\fmtTokens{A~&^^41é

        B}
        \def\fmtBrace#1#{(#1)}
        \dump
        """#
        let body = #"\typeout{\meaning\fmtTokens}\fmtBrace Alpha{Beta}."#
        let cold = try load(source: source, body: body)
        let hot = try load(cold.archive(), source: source, body: body)
        XCTAssertEqual(hot.disposition, .restored)
        let page = try hot.compile(entry: "main.tex").document
        XCTAssertEqual(page.pages.flatMap(\.runs).map(\.text).joined(), "(Alpha)Beta.")
        XCTAssertEqual(try Baren.json(cold.compile(entry: "main.tex").document), try Baren.json(page))
        XCTAssertEqual(try hot.archive().contents, try cold.archive().contents)
    }

    func testReferencedFontBytesNamesAndVersions() throws {
        let source = #"\font\fmtFirst=ptmb\relax\font\fmtSecond=ptmb\relax\dump"#
        let body = #"\typeout{width-\number\fontcharwd\fmtSecond65}X"#
        let regular = Data(PackageResources.cmr10_tfm)
        let a = try load(source: source, body: body, metrics: regular).archive()
        let hot = try load(a, source: source, body: body, metrics: regular)
        XCTAssertEqual(hot.disposition, .restored)
        XCTAssertEqual(try hot.compile(entry: "main.tex").document.messages, ["width-491521"])
        let fresh = try load(a, source: source, body: body, metrics: Data(PackageResources.cmbx10_tfm))
        XCTAssertEqual(fresh.disposition, .rebuilt(.font))
        XCTAssertEqual(try fresh.compile(entry: "main.tex").document.messages, ["width-569796"])
        let sameWidth = try load(a, source: source, body: body, metrics: Data(PackageResources.cmsl10_tfm))
        XCTAssertEqual(sameWidth.disposition, .rebuilt(.font))
        XCTAssertEqual(try sameWidth.compile(entry: "main.tex").document.messages, ["width-491521"])
        XCTAssertEqual(try load(a, source: source, metrics: regular, versions: ["ptmb.tfm": "2"]).disposition,
                       .rebuilt(.font))
        XCTAssertThrowsError(try load(a, source: source))
        XCTAssertThrowsError(try load(a, source: source, metrics: Data([0])))
        let local = #"\font\fmtFace=cmr10\relax\dump"#
        let b = try load(source: local).archive()
        // The bundled profile cannot resolve cmr10. Rebuilding must
        // surface that failure instead of retaining the saved binding.
        XCTAssertThrowsError(try load(b, source: local, fonts: .bundled)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font: cmr10"))
        }
    }

    func testPrecancelledArchiveIsNotARecoverableMiss() async throws {
        let candidate = try load().archive()
        let task = Task.detached {
            let project = try FormatProject(sources: ["a.tex"], files: ["a.tex": #"\dump"#],
                                            fontProfile: .bundled, engineProfile: .dvi,
                                            identity: .init(implementation: "v2", authority: "new"))
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try project.archive(); return false }
            catch is CancellationError {}
            do {
                _ = try FormatProject(sources: ["a.tex"], files: ["a.tex": #"\dump"#],
                                      fontProfile: .bundled, engineProfile: .dvi,
                                      identity: .init(implementation: "v2", authority: "new"),
                                      restoring: candidate)
                return false
            } catch is CancellationError { return true }
        }
        let cancelled = try await task.value
        XCTAssertTrue(cancelled)
    }

    func testCacheEnvelopeAndMalformedRecords() throws {
        let a = try load().archive()
        func check(_ bytes: Data, _ miss: FormatMiss = .invalid, line: UInt = #line) throws {
            let candidate = Archive(contents: bytes, trustedSHA256: DisplayCatalogDigest.sha256(bytes))
            XCTAssertEqual(try load(candidate).disposition, .rebuilt(miss), line: line)
        }
        let slice = (Data([1]) + a.contents).dropFirst()
        XCTAssertEqual(try load(.init(contents: slice, trustedSHA256: a.trustedSHA256)).disposition, .restored)
        let wrong = try load(source: #"\def\fmtWord{B}\dump"#).archive()
        XCTAssertEqual(try load(.init(contents: wrong.contents, trustedSHA256: a.trustedSHA256)).disposition,
                       .rebuilt(.invalid))
        try check(a.contents.dropFirst())
        try check(a.contents.dropLast())
        try check(a.contents + [0])
        var edited = a.contents
        edited[FormatWire.magic.count] += 1
        try check(edited, .version)
        edited.replaceSubrange(8..<12, with: [255, 255, 255, 255])
        try check(edited, .version)
        edited = a.contents
        edited.replaceSubrange(12..<16, with: [255, 255, 255, 255])
        try check(edited)
        edited = a.contents
        edited[edited.count - 5] = 255
        try check(edited)
        let oversized = Archive(contents: Data(count: FormatWire.byteLimit + 1), trustedSHA256: a.trustedSHA256)
        XCTAssertEqual(try load(oversized).disposition, .rebuilt(.invalid))
        func unidentified(_ restore: Archive?) throws -> FormatProject {
            try FormatProject(sources: ["defs.tex"], files: ["defs.tex": #"\dump"#], fontProfile: .bundled,
                              engineProfile: .standard, restoring: restore)
        }
        XCTAssertThrowsError(try unidentified(nil).archive())
        XCTAssertThrowsError(try unidentified(a))
    }
}
