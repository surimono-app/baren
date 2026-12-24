import Foundation
import XCTest
@testable import BarenCore

final class PhysicalInputByteTests: XCTestCase {
    private func compile(_ source: Data, files: [String: String] = [:]) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: files, byteFiles: ["main.tex": source])
    }

    private func text(_ result: CompilationOutput) -> String {
        result.document.pages.flatMap(\.runs).map(\.text).joined()
    }

    func testInputIdentityUsesBytesNotCanonicalEquivalence() throws {
        // These strings compare equal, and the last two have equal lengths.
        for (left, right) in [("é", "e\u{301}"), ("a\u{323}\u{307}", "a\u{307}\u{323}")] {
            XCTAssertEqual(left, right)
            XCTAssertFalse(TeXInputFile.text(left).sameBytes(as: .text(right)))
            XCTAssertTrue(TeXInputFile.text(left).sameBytes(as: TeXInputFile(data: Data(left.utf8))))
        }
        #if canImport(Darwin)
        // A bridged UTF-16 string has no contiguous UTF-8 to compare.
        let units: [unichar] = [0x65, 0x301]
        let bridged = NSString(characters: units, length: units.count) as String
        XCTAssertTrue(TeXInputFile.text(bridged).sameBytes(as: .text("e\u{301}")))
        XCTAssertTrue(TeXInputFile.text("e\u{301}").sameBytes(as: .text(bridged)))
        XCTAssertFalse(TeXInputFile.text(bridged).sameBytes(as: .text("e\u{300}")))
        #endif
        // A byte-order mark can be dropped when decoding, never when comparing.
        let mark = Data([0xEF, 0xBB, 0xBF]) + Data("A".utf8)
        XCTAssertFalse(TeXInputFile(data: mark).sameBytes(as: TeXInputFile(data: Data("A".utf8))))
        XCTAssertTrue(TeXInputFile(data: mark).sameBytes(as: TeXInputFile(data: mark)))
    }

    func testFontWidthPrimitivesStillDependOnTheFontProfile() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \typeout{\ifdefined\fontcharwd Y\else N\fi\ifdefined\rpcode Y\else N\fi\ifdefined\pdfoutput Y\else N\fi\ifdefined\def Y\else N\fi}
        X\end{document}
        """#
        for (profile, expected) in [(BarenFontProfile.bundled, "NNYY"), (.computerModern, "YYYY")] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                  fontProfile: profile, engineProfile: .pdfTeX)
            XCTAssertEqual(result.document.messages, [expected])
        }
    }

    func testBadByteInPhysicalCommentAndValidUTF8AfterIt() throws {
        let bytes = Data(#"\documentclass{baren}\begin{document}\typeout{A}% "#.utf8)
            + Data([0xC3, 0xFF, 13, 10]) + Data(#"\typeout{正しい}X\end{document}"#.utf8)
        XCTAssertEqual(try compile(bytes).document.messages, ["A", "正しい"])
    }

    func testUnassignedByteInTextAndEscapedPercentReportPhysicalPosition() {
        for prefix in ["A", #"\%"#, #"\catcode37=12 %"#] {
            let bytes = Data("\\documentclass{baren}\\begin{document}\r\n".utf8)
                + Data(prefix.utf8) + Data([0xED]) + Data(#"\end{document}"#.utf8)
            XCTAssertThrowsError(try compile(bytes)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point.line, 2)
                XCTAssertEqual(diagnostic?.point.column, prefix.count + 1)
                XCTAssertTrue(diagnostic?.reason.contains("0xED") == true)
            }
        }
    }

    func testNewCommentCategoryAndIgnoredSuffix() throws {
        let start = Data(#"\documentclass{baren}\begin{document}\catcode33=14 X!"#.utf8)
        let source = start + Data([0xA4]) + Data("\n\\end{document}\n".utf8) + Data([0xFF])
        XCTAssertTrue(try text(compile(source)).contains("X"))
    }

    func testActiveOctetAndGroupRestoration() throws {
        let prefix = Data(#"\documentclass{baren}\begin{document}{\catcode233=13 \def^^e9{SEEN}\typeout{"#.utf8)
        let source = prefix + Data([0xE9]) + Data("}}\n".utf8)
        let read = try compile(source + Data(#"X\end{document}"#.utf8))
        XCTAssertEqual(read.document.messages, ["SEEN"])
        XCTAssertThrowsError(try compile(source + Data([0xE9]) + Data(#"\end{document}"#.utf8))) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.point.line, 2)
        }
    }

    func testValidUTF8SequenceStillSplitsWhenItsPhysicalBytesAreActive() throws {
        let body = Data(#"\documentclass{baren}\begin{document}{\catcode195=13\catcode169=13\def^^c3{ONE}\def^^a9{TWO}\typeout{"#.utf8)
            + Data([0xc3, 0xa9]) + Data(#"}}X\end{document}"#.utf8)
        XCTAssertEqual(try compile(body).document.messages, ["ONETWO"])
    }

    func testMalformedPrefixPreservesEveryOctetAndScalar() {
        let data = Data([0x41, 0xC3, 0xA9, 0xE1, 0x80, 0x7A, 0xFF])
        let source = TeXInputFile(data: data).forTeX()
        XCTAssertEqual(source.text.unicodeScalars.map(\.value), [65, 233, 225, 128, 122, 255])
        XCTAssertEqual(source.rawOctets, [2, 3, 5])
    }

    func testPTeXDecodesJISWhilePreservingAnInvalidOctetInAComment() throws {
        let raw = Data([0x1b, 0x24, 0x42, 0x46, 0x7c, 0x4b, 0x5c, 0x1b, 0x28, 0x42, 0x25, 0xff])
        let decoded = try PTeXSourceEncoding.decode(TeXInputFile(data: raw), path: "paper.tex").forTeX()
        XCTAssertEqual(decoded.text, "日本%ÿ")
        XCTAssertEqual(decoded.rawOctets, [3])
    }

    func testPNGAtEPSBoundingBoxReadIsNotATextDecodingFailure() throws {
        let png = try XCTUnwrap(Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
        let package = #"""
        \ProvidesPackage{graphics}
        \newif\ifGread@
        \def\Gread@eps@aux#1{%
          \Gread@true
          \loop
            \read1 to\@tempa
            \Gread@false
          \ifGread@
          \repeat}
        \def\probe{\Gread@eps@aux{figure.png}}
        \def\other{\read1 to\@tempa}
        """#
        func read(_ command: String, path: String = "figure.png", bytes: Data = png) throws -> CompilationOutput {
            let main = #"""
            \documentclass{baren}\usepackage{graphics}\begin{document}
            \openin1=\#(path) \#(command)\closein1 X\end{document}
            """#
            return try Baren.compileProject(entry: "main.tex", files: ["main.tex": main, "graphics.sty": package],
                                            byteFiles: [path: bytes])
        }
        for path in ["figure.png", "figure.PNG"] {
            XCTAssertThrowsError(try read(#"\probe"#, path: path)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point, SourcePoint(file: path, line: 1, column: 1))
                XCTAssertEqual(diagnostic?.reason, "Unsupported PNG image in an EPS bounding box scan")
                XCTAssertNil(diagnostic?.missingInput)
                XCTAssertEqual(diagnostic?.requirement, .pngInEPSReader)
            }
        }
        // Keep the original read token and its source location, but append
        // a command to the scanner after the package has finished loading.
        let changed = #"""
        \makeatletter
        \expandafter\def\expandafter\Gread@eps@aux\expandafter#\expandafter1\expandafter
          {\Gread@eps@aux{#1}\typeout{changed}}
        \makeatother\probe
        """#
        for (command, bytes) in [(changed, png), (#"\read1 to\value"#, png), (#"\other"#, png), (#"\input{figure.png}"#, png),
                                 (#"\probe"#, Data(png.prefix(16)))] {
            XCTAssertThrowsError(try read(command, bytes: bytes)) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point, SourcePoint(file: "figure.png", line: 1, column: 1))
                XCTAssertTrue(diagnostic?.reason.contains("Input byte 0x89") == true, "\(error)")
            }
        }
        XCTAssertTrue(text(try read(#"\probe"#, bytes: Data("%!PS-Adobe-3.0 EPSF-3.0\n".utf8))).contains("X"))
        for command in ["", #"\readline1 to\value"#, #"\catcode137=12 \probe"#] {
            XCTAssertTrue(text(try read(command)).contains("X"))
        }
    }

    func testReadAndReadlineRetainRawByteSpelling() throws {
        let entry = #"""
        \documentclass{baren}\begin{document}
        \openin1=notes.tex
        \read1 to \first\typeout{\first}
        \readline1 to \second\def\grab#1#2\STOP{\typeout{\number`#1}}\expandafter\grab\second\STOP X
        \end{document}
        """#
        let raw = Data("ok % ".utf8) + Data([0xFE, 13, 10, 0xE9])
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": entry],
                                              byteFiles: ["notes.tex": raw])
        XCTAssertEqual(result.document.messages.map { $0.trimmingCharacters(in: .whitespaces) }, ["ok", "233"])
    }

    func testDirectoryCacheAndPortableRoundTripUseOriginalBytes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = #"\documentclass{baren}\begin{document}\input{body}\end{document}"#
        try Data(entry.utf8).write(to: root.appendingPathComponent("main.tex"))
        let url = root.appendingPathComponent("body.tex")
        let content = Data("Alpha % ".utf8) + Data([0xFF, 10])
        try content.write(to: url)
        var cache = BarenCompilationCache()
        let first = try cache.compileProject(entry: "main.tex", root: root)
        _ = try cache.compileProject(entry: "main.tex", root: root)
        XCTAssertTrue(cache.reusedLastCompilation)
        try (Data("Beta % ".utf8) + Data([0xFE, 10])).write(to: url)
        XCTAssertTrue(try text(cache.compileProject(entry: "main.tex", root: root)).contains("Beta"))
        XCTAssertFalse(cache.reusedLastCompilation)
        try content.write(to: url)
        let portable = try Baren.portableProject(entry: "main.tex", root: root)
        let decoded = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(portable))
        XCTAssertNil(decoded.files["body.tex"])
        XCTAssertEqual(decoded.byteFiles?["body.tex"], content)
        let replay = try Baren.compileProject(entry: decoded.entry, files: decoded.files, byteFiles: decoded.byteFiles ?? [:])
        XCTAssertEqual(try JSONEncoder.sorted.encode(first.document), try JSONEncoder.sorted.encode(replay.document))
    }

    func testByteInputsShareVirtualProjectLimitsAndNames() throws {
        XCTAssertThrowsError(try ProjectInputs(files: ["main.tex": "A"], byteFiles: ["./main.tex": Data([0xFF])]))
        XCTAssertThrowsError(try ProjectInputs(files: [:], byteFiles: ["../x": Data([0xFF])]))
        XCTAssertThrowsError(try ProjectInputs(files: [:], byteFiles: ["big": Data(repeating: 0xFF, count: ProjectInputs.fileLimit + 1)]))
    }

    func testUTF8BOMCountsTowardPhysicalLimitsAndDependencyIdentity() throws {
        let raw = Data([0xEF, 0xBB, 0xBF, 0x58])
        let file = TeXInputFile(data: raw)
        XCTAssertEqual(file.byteCount, 4)
        XCTAssertEqual(try file.utf8Text(path: "main.tex"), "X")
        XCTAssertFalse(file.sameBytes(as: .text("X")))
        XCTAssertTrue(file.sameBytes(as: TeXInputFile(data: raw)))
        XCTAssertThrowsError(try ProjectInputs(files: [:], byteFiles: ["main.tex":
            Data([0xEF, 0xBB, 0xBF]) + Data(repeating: 32, count: ProjectInputs.fileLimit)]))

        var cache = BarenCompilationCache()
        _ = try cache.compileProject(entry: "main.tex", files: [:], byteFiles: ["main.tex": Data("X".utf8)])
        _ = try cache.compileProject(entry: "main.tex", files: [:], byteFiles: ["main.tex": raw])
        XCTAssertFalse(cache.reusedLastCompilation)
        _ = try cache.compileProject(entry: "main.tex", files: [:], byteFiles: ["main.tex": raw])
        XCTAssertTrue(cache.reusedLastCompilation)
    }

    func testPortableProjectRetainsThePhysicalUTF8BOM() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let raw = Data([0xEF, 0xBB, 0xBF]) + Data("X".utf8)
        try raw.write(to: root.appendingPathComponent("main.tex"))
        let portable = try Baren.portableProject(entry: "main.tex", root: root)
        XCTAssertEqual(portable.byteFiles?["main.tex"], raw)
        XCTAssertNil(portable.files["main.tex"])
        XCTAssertTrue(try text(compile(portable.byteFiles!["main.tex"]!)).contains("X"))
    }

    func testCacheDistinguishesStringBOMFromDecodedByteBOMInBothDirections() throws {
        let entry = "\\documentclass{baren}\\catcode\"FEFF=13 \\def\u{FEFF}{Prefix }\\begin{document}\\input{body}\\end{document}"
        let body = "\u{FEFF}Body\n"
        let raw = Data(body.utf8)
        let stringFiles = ["main.tex": entry, "body.tex": body]
        let mainFile = ["main.tex": entry]
        let byteFiles = ["body.tex": raw]
        let freshString = try Baren.compileProject(entry: "main.tex", files: stringFiles)
        let freshBytes = try Baren.compileProject(entry: "main.tex", files: mainFile, byteFiles: byteFiles)
        XCTAssertTrue(text(freshString).contains("Prefix"))
        XCTAssertTrue(text(freshString).contains("Body"))
        XCTAssertFalse(text(freshBytes).contains("Prefix"))
        XCTAssertTrue(text(freshBytes).contains("Body"))

        var cache = BarenCompilationCache()
        for useBytes in [false, true, false] {
            let files = useBytes ? mainFile : stringFiles
            let bytes = useBytes ? byteFiles : [:]
            let expected = useBytes ? freshBytes : freshString
            let result = try cache.compileProject(entry: "main.tex", files: files, byteFiles: bytes)
            XCTAssertFalse(cache.reusedLastCompilation)
            XCTAssertEqual(try JSONEncoder.sorted.encode(result.document), try JSONEncoder.sorted.encode(expected.document))
            XCTAssertEqual(result.auxiliary.files, expected.auxiliary.files)
            _ = try cache.compileProject(entry: "main.tex", files: files, byteFiles: bytes)
            XCTAssertTrue(cache.reusedLastCompilation)
        }

        _ = try cache.compileProject(entry: "main.tex", files: ["main.tex": entry, "body.tex": "Body\n"])
        _ = try cache.compileProject(entry: "main.tex", files: mainFile, byteFiles: ["body.tex": Data("Body\n".utf8)])
        XCTAssertTrue(cache.reusedLastCompilation)
    }

    func testMappedBytesCannotMutateAnEarlierCacheObservation() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let raw = Data("Alpha % ".utf8) + Data([0xFF]) + Data(repeating: 32, count: 524_288) + Data([10])
        try raw.write(to: url)
        let mapped = try Data(contentsOf: url, options: .alwaysMapped)
        let owned = TeXInputFile(data: mapped)
        var cache = BarenCompilationCache()
        let entry = #"\documentclass{baren}\begin{document}\input{body}\end{document}"#
        let first = try cache.compileProject(entry: "main.tex", files: ["main.tex": entry], byteFiles: ["body.tex": mapped])
        XCTAssertTrue(text(first).contains("Alpha"))
        let writer = try FileHandle(forUpdating: url)
        try writer.write(contentsOf: Data([66]))
        try writer.close()
        XCTAssertTrue(owned.forTeX().text.hasPrefix("Alpha"))
        let changed = try Data(contentsOf: url, options: .alwaysMapped)
        let second = try cache.compileProject(entry: "main.tex", files: ["main.tex": entry], byteFiles: ["body.tex": changed])
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertTrue(text(second).contains("Blpha"))
    }
}

private extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
