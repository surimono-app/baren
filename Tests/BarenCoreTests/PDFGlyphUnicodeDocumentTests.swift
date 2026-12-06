import Foundation
import XCTest
@testable import BarenCore

final class PDFGlyphUnicodeDocumentTests: XCTestCase {
    private func source(_ registrations: String) -> String {
        "\\documentclass{baren}\n" + registrations + "\n" +
        #"\begin{document}\noindent A fi $x$ \href{https://example.org}{A}\end{document}"#
    }

    private func compile(_ registrations: String, reader: ReaderPageLayout? = nil,
                         profile: BarenEngineProfile = .standard) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": source(registrations)],
                          fontProfile: .computerModern, engineProfile: profile, readerLayout: reader)
    }

    func testUnregisteredLegacyDocumentKeepsItsJSONShape() throws {
        let legacy = Data(#"{"inputs":[],"messages":[],"pages":[],"producer":"legacy","units":"sp","version":1}"#.utf8)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: legacy)
        XCTAssertNil(decoded.pdfGlyphToUnicodeMappings)
        XCTAssertNil(decoded.explicitPDFGlyphUnicodeMapping(for: "A", texFont: "cmr10"))
        XCTAssertEqual(try Baren.json(decoded), legacy)
        let output = try compile(#"\relax"#)
        XCTAssertNil(output.pdfGlyphToUnicodeMappings)
        XCTAssertFalse(String(decoding: try Baren.json(output), as: UTF8.self).contains("pdfGlyphToUnicodeMappings"))
    }

    func testRawHexadecimalAndSuppressionRoundTripWithoutUnicodeConversion() throws {
        let document = try compile(#"\pdfglyphtounicode{A}{0042}\pdfglyphtounicode{fi}{0066 0069}\pdfglyphtounicode{tfm:cmr10/A}{110000}\pdfglyphtounicode{odd}{0042 00043}\pdfglyphtounicode{surrogate}{D800}"#)
        let expected: [String: PDFGlyphUnicodeMapping] = [
            "A": .destination(hexadecimal: "0042"), "fi": .destination(hexadecimal: "00660069"),
            "tfm:cmr10/A": .suppressed, "odd": .destination(hexadecimal: "004200043"),
            "surrogate": .destination(hexadecimal: "D800")
        ]
        XCTAssertEqual(document.pdfGlyphToUnicodeMappings, expected)
        let encoded = try Baren.json(document)
        let object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        let table = object["pdfGlyphToUnicodeMappings"] as! [String: Any]
        XCTAssertTrue(table["tfm:cmr10/A"] is NSNull)
        XCTAssertEqual(table["surrogate"] as? String, "D800")
        XCTAssertEqual(table["odd"] as? String, "004200043")
        let roundTrip = try JSONDecoder().decode(PageDocument.self, from: encoded)
        XCTAssertEqual(roundTrip.pdfGlyphToUnicodeMappings, expected)
        XCTAssertEqual(try Baren.json(roundTrip), encoded)
    }

    func testFontSpecificMappingAndSuppressionTakePriorityOverGlobalEntry() throws {
        let document = try compile(#"\pdfglyphtounicode{A}{0042}\pdfglyphtounicode{tfm:cmr10/A}{0043}\pdfglyphtounicode{tfm:cmr7/A}{110000}"#)
        XCTAssertEqual(document.explicitPDFGlyphUnicodeMapping(for: "A"), .destination(hexadecimal: "0042"))
        XCTAssertEqual(document.explicitPDFGlyphUnicodeMapping(for: "A", texFont: "cmr10"), .destination(hexadecimal: "0043"))
        XCTAssertEqual(document.explicitPDFGlyphUnicodeMapping(for: "A", texFont: "cmr7"), .suppressed)
        XCTAssertEqual(document.explicitPDFGlyphUnicodeMapping(for: "A", texFont: "cmr12"), .destination(hexadecimal: "0042"))
        XCTAssertNil(document.explicitPDFGlyphUnicodeMapping(for: "uni0041", texFont: "cmr10"))
        XCTAssertNil(document.explicitPDFGlyphUnicodeMapping(for: "A.alt", texFont: "cmr10"))
    }

    func testMetadataDoesNotChangeGlyphsCoordinatesInkLinksOrClassicDVI() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            let plain = try compile(#"\relax"#, profile: profile)
            var registered = try compile(#"\pdfglyphtounicode{A}{1F600}\pdfglyphtounicode{fi}{0058 0059}"#, profile: profile)
            XCTAssertNotNil(registered.pdfGlyphToUnicodeMappings)
            XCTAssertEqual(try registered.classicDVI(), try plain.classicDVI())
            registered.pdfGlyphToUnicodeMappings = nil
            XCTAssertEqual(try Baren.json(registered), try Baren.json(plain))
        }
    }

    func testReaderScalingPreservesMetadataWithoutChangingThePage() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 12, right: 10, bottom: 15, left: 12.5),
                                      textScalePercent: 137)
        let plain = try compile(#"\relax"#, reader: reader)
        var registered = try compile(#"\pdfglyphtounicode{A}{0042}"#, reader: reader)
        XCTAssertEqual(registered.pdfGlyphToUnicodeMappings, ["A": .destination(hexadecimal: "0042")])
        registered.pdfGlyphToUnicodeMappings = nil
        XCTAssertEqual(try Baren.json(registered), try Baren.json(plain))
    }

    func testFinalAuxiliaryReplayReplacesTheEarlierPageProbeTable() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-glyph-unicode-boundaries/auxiliary-replay.tex")
        let source = try String(contentsOf: fixtures, encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertEqual(output.document.pdfGlyphToUnicodeMappings, ["A": .destination(hexadecimal: "0042")])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text), ["A"])
    }

    func testOnlyTheFinalPassAndCurrentJobPublishRegistrations() throws {
        let source = #"\documentclass{baren}\begin{document}\makeatletter\ifcsname r@target\endcsname\else\pdfglyphtounicode{A}{0042}\fi\makeatother\pageref{target}\label{target}A\end{document}"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.auxiliary.status, .stable)
        XCTAssertGreaterThan(output.auxiliary.passes, 1)
        XCTAssertNil(output.document.pdfGlyphToUnicodeMappings)
        let registered = try compile(#"\pdfglyphtounicode{A}{0043}"#)
        XCTAssertEqual(registered.explicitPDFGlyphUnicodeMapping(for: "A"), .destination(hexadecimal: "0043"))
        XCTAssertNil(try compile(#"\relax"#).pdfGlyphToUnicodeMappings)
    }

    func testPassLimitWarningDoesNotDiscardTheCompletedPassMetadata() throws {
        let source = #"\documentclass{baren}\pdfglyphtounicode{A}{005A}\begin{document}\pageref{target}\label{target}A\end{document}"#
        let output = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], maxPasses: 1)
        XCTAssertEqual(output.auxiliary.status, .passLimit)
        XCTAssertTrue(output.document.messages.contains("Cross-references did not stabilize by pass 1"))
        XCTAssertEqual(output.document.pdfGlyphToUnicodeMappings, ["A": .destination(hexadecimal: "005A")])
    }

    func testFrozenOriginalMappingsReachThePublicPageDocument() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-glyph-unicode")
        let records = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        for (name, record) in records["cases"] as! [String: [String: Any]] where record["exit"] as! Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let expected = (record["mappings"] as! [String: Any]).mapValues {
                $0 is NSNull ? PDFGlyphUnicodeMapping.suppressed : .destination(hexadecimal: $0 as! String)
            }
            XCTAssertEqual(document.pdfGlyphToUnicodeMappings ?? [:], expected, name)
        }
    }

    func testEmbeddedHTMLRetainsEscapedMetadataWithoutInjectingMarkup() throws {
        var document = try compile(#"\pdfglyphtounicode{A}{0042}"#)
        let key = #"</script><script>throw Error("metadata")</script>"#
        document.pdfGlyphToUnicodeMappings?[key] = .destination(hexadecimal: "0043")
        let html = try Baren.html(document)
        let marker = #"<script type="application/json" id="baren-document">"#
        let start = try XCTUnwrap(html.range(of: marker)).upperBound
        let end = try XCTUnwrap(html.range(of: "</script>", range: start..<html.endIndex)).lowerBound
        let payload = String(html[start..<end])
        XCTAssertFalse(payload.contains("<"))
        let decoded = try JSONDecoder().decode(PageDocument.self, from: Data(payload.utf8))
        XCTAssertEqual(decoded.pdfGlyphToUnicodeMappings, document.pdfGlyphToUnicodeMappings)
        XCTAssertFalse(html.contains(key))
    }

    func testNonStringMetadataValuesAreRejectedDuringDecoding() throws {
        let document = try compile(#"\relax"#)
        var data = try JSONSerialization.jsonObject(with: Baren.json(document)) as! [String: Any]
        let invalidValues: [Any] = [42, true, ["hex": "0042"], ["0042"]]
        for invalid in invalidValues {
            data["pdfGlyphToUnicodeMappings"] = ["A": invalid]
            XCTAssertThrowsError(try JSONDecoder().decode(PageDocument.self, from: JSONSerialization.data(withJSONObject: data)))
        }
    }
}
