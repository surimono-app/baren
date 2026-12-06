import Foundation
import XCTest
@testable import BarenCore

final class PDFGlyphUnicodeTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-glyph-unicode")
    }

    private func cases() throws -> [String: [String: Any]] {
        let value = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        return value["cases"] as! [String: [String: Any]]
    }

    private func evaluate(_ filename: String, profile: BarenEngineProfile) throws -> EngineResult {
        let source = try String(contentsOf: fixtures.appendingPathComponent(filename), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
    }

    func testFrozenOriginalDestinationsWarningsAndExecutionOrder() throws {
        for (name, expected) in try cases().sorted(by: { $0.key < $1.key }) where expected["exit"] as! Int == 0 {
            var mappings: [String: PDFGlyphUnicodeMapping] = [:]
            for (glyph, value) in expected["mappings"] as! [String: Any] {
                mappings[glyph] = value is NSNull ? .suppressed : .destination(hexadecimal: value as! String)
            }
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try evaluate(name, profile: profile)
                XCTAssertEqual(result.pdfGlyphToUnicodeMappings, mappings, name)
                let trace = result.messages.flatMap { $0.components(separatedBy: .newlines) }.filter { $0.hasPrefix("BAREN-") }
                XCTAssertEqual(trace, expected["trace"] as! [String], name)
                let warnings = result.messages.filter { $0.hasPrefix("ToUnicode warning: ") }
                    .map { String($0.dropFirst("ToUnicode warning: ".count)) }
                XCTAssertEqual(warnings, expected["warnings"] as! [String], name)
            }
        }
    }

    func testFrozenOriginalPrefixAndArgumentRejections() throws {
        for (name, expected) in try cases().sorted(by: { $0.key < $1.key }) where expected["exit"] as! Int != 0 {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try evaluate(name, profile: profile), name) { error in
                    let diagnostic = error as? EngineDiagnostic
                    XCTAssertEqual(diagnostic?.point.file, "main.tex", name)
                    XCTAssertTrue(diagnostic?.reason.contains(expected["nativeDiagnostic"] as! String) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }

    func testSeparateJobsAndReturnedResultsDoNotShareRegistrations() throws {
        var first = try evaluate("tfm-specific.tex", profile: .standard)
        let snapshot = first
        first.pdfGlyphToUnicodeMappings["A"] = .suppressed
        XCTAssertEqual(snapshot.pdfGlyphToUnicodeMappings["A"], .destination(hexadecimal: "0042"))
        XCTAssertEqual(snapshot.pdfGlyphToUnicodeMappings["tfm:cmr10/A"], .destination(hexadecimal: "0043"))

        let next = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": ""])
        XCTAssertTrue(next.pdfGlyphToUnicodeMappings.isEmpty)
        XCTAssertEqual(try evaluate("short.tex", profile: .dvi).pdfGlyphToUnicodeMappings,
                       ["A": .destination(hexadecimal: "0042")])
    }

    func testAuxiliaryReplayStopsBeforeDiscardingPersistentRegistrations() throws {
        let path = fixtures.deletingLastPathComponent()
            .appendingPathComponent("pdf-glyph-unicode-boundaries/auxiliary-replay.tex")
        let source = try String(contentsOf: path, encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                           "Glyph-to-Unicode registration during auxiliary replay is unsupported")
        }
    }

    func testPDFTeXRegistrationIsAbsentFromJapaneseProfiles() throws {
        let source = #"\ifdefined\pdfglyphtounicode\typeout{UNEXPECTED}\else\typeout{ABSENT}\fi"#
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile)
            XCTAssertEqual(result.messages, ["ABSENT"])
            XCTAssertTrue(result.pdfGlyphToUnicodeMappings.isEmpty)
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"\pdfglyphtounicode{A}{0042}"#], engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("pdfglyphtounicode"))
            }
        }
    }

    func testPinnedStockFileRetainsEveryExplicitRegistrationWhenAvailable() throws {
        let root = ProcessInfo.processInfo.environment["BAREN_REFERENCE_TEXMF_DIST"] ?? "/usr/share/texlive/texmf-dist"
        let path = URL(fileURLWithPath: root).appendingPathComponent("tex/generic/pdftex/glyphtounicode.tex")
        guard FileManager.default.isReadableFile(atPath: path.path) else {
            throw XCTSkip("Set BAREN_REFERENCE_TEXMF_DIST to a TeX tree containing the pinned glyph mapping file")
        }
        let data = try Data(contentsOf: path)
        guard try sourceSHA256(data) == "395e568c1f4db5e89013e6aa4aac22a668b543256a20b4349436070356870851" else {
            throw XCTSkip("Installed glyph mapping file differs from the frozen original source")
        }
        let result = try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"\input{glyphtounicode.tex}"#,
            "glyphtounicode.tex": String(decoding: data, as: UTF8.self)
        ], engineProfile: .dvi)
        XCTAssertEqual(result.pdfGlyphToUnicodeMappings.count, 5_505)
        XCTAssertEqual(result.pdfGlyphToUnicodeMappings["A"], .destination(hexadecimal: "0041"))
        XCTAssertEqual(result.pdfGlyphToUnicodeMappings["fi"], .destination(hexadecimal: "00660069"))
        XCTAssertEqual(result.pdfGlyphToUnicodeMappings["Omega"], .destination(hexadecimal: "2126"))
        XCTAssertFalse(result.pdfGlyphToUnicodeMappings.values.contains(.suppressed))
        XCTAssertTrue(result.messages.isEmpty)
        XCTAssertTrue(result.inputs.contains("glyphtounicode.tex"))
    }

    private func sourceSHA256(_ data: Data) throws -> String {
        let search = ProcessInfo.processInfo.environment["PATH", default: ""].split(separator: ":")
        let candidates = ["sha256sum", "shasum"].flatMap { name in
            search.map { URL(fileURLWithPath: String($0)).appendingPathComponent(name) }
        }
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw XCTSkip("A SHA-256 command is required to verify the external reference source")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = executable
        process.arguments = executable.lastPathComponent == "shasum" ? ["-a", "256"] : []
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(data)
        input.fileHandleForWriting.closeFile()
        let digest = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: digest, as: UTF8.self).split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
    }
}
