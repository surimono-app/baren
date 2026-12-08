import Foundation
import XCTest
@testable import BarenCore

final class DocumentViewTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/document-view")
    private let point = SourcePoint(file: "main.tex", line: 1, column: 1)

    private func compile(_ name: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let original = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
            fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    func testShippedMetadataMatchesFrozenOriginalPDFCatalog() throws {
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        let cases = expected["cases"] as! [String: [String: Any]]
        for (name, frozen) in cases.sorted(by: { $0.key < $1.key }) {
            let stem = String(name.dropLast(4))
            if frozen["supported"] as! Bool {
                let document = try compile(stem)
                XCTAssertEqual(document.pages.count, frozen["referencePages"] as? Int, name)
                let encoded = try JSONSerialization.jsonObject(with: Baren.json(document)) as! [String: Any]
                let actual = encoded["documentView"] as? NSDictionary
                XCTAssertEqual(actual, frozen["referenceDocumentView"] as? NSDictionary, name)
                XCTAssertTrue(document.pages.allSatisfy { $0.rules.isEmpty }, name)
            } else {
                XCTAssertThrowsError(try compile(stem), name) { error in
                    XCTAssertTrue(String(describing: error).contains(frozen["diagnostic"] as! String), "\(name): \(error)")
                }
            }
        }
    }

    func testMetadataSurvivesJSONHTMLReaderAndDVI() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12), textScalePercent: 137)
        let document = try compile("fractional-xyz", reader: reader)
        let encoded = try Baren.json(document)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: encoded)
        XCTAssertEqual(document.documentView, decoded.documentView)
        XCTAssertTrue(try Baren.html(document).contains("\"documentView\""))
        let dvi = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("/Page 2 /View [/XYZ -10.25 20.5 1.25 ] /DOCVIEW pdfmark"))
        XCTAssertEqual(dvi.components(separatedBy: "/DOCVIEW pdfmark").count - 1, 1)
    }

    func testPDFTeXProfileDoesNotApplyRawPostScriptDOCVIEW() throws {
        let document = try compile("exact", profile: .standard)
        XCTAssertNil(document.documentView)
        XCTAssertTrue(document.pages.allSatisfy { $0.rules.isEmpty })
        XCTAssertNil(try compile("baseline").documentView)
    }

    func testKnownSpecialDoesNotAffectDrawingOrColorState() throws {
        let baseline = try compile("baseline"), changed = try compile("exact")
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.xSP), changed.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.ySP), changed.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.advanceSP), changed.pages.flatMap(\.runs).map(\.advanceSP))
    }

    func testUnknownCodeMalformedOperandsAndLimitsRemainExplicit() throws {
        let bodies = ["", "/PageMode /FullScreen", "/Action << /S /JavaScript >>",
                      "/Page 0 /View [/Fit]", "/Page -1 /View [/Fit]", "/Page 1.0 /View [/Fit]",
                      "/Page 65536 /View [/Fit]", "/Page 1 /View [/XYZ 1 2]", "/Page 1 /View [/Fit 2]",
                      "/Page 1 /View [/FitH NaN]", "/Page 1 /View [/FitH 1e3]",
                      "/Page 1 /View [/FitH 1000001]", "/Page 1 /View [/FitH {1}]",
                      "/Page 1 /View [/FitH (1)]", "/Page 1 /View [/FitH 1%comment]",
                      "/PageMode /UseNone /PageMode /UseThumbs", String(repeating: "x", count: 4096)]
        for body in bodies {
            XCTAssertThrowsError(try DocumentViewSpecial.parse("ps:SDict begin [ " + body + " /DOCVIEW pdfmark end", at: point), body)
        }
        XCTAssertNil(try DocumentViewSpecial.parse("ps: arbitrary code", at: point))
        XCTAssertNil(try DocumentViewSpecial.parse("ps:SDict begin [/Title (test) /DOCINFO pdfmark end", at: point))
    }

    func testSupportedDecimalRetainsItsValueWhenDVIReencoded() throws {
        for number in [".0001", ".000123456",
                       "." + String(repeating: "0", count: 62) + "1"] {
            let original = try XCTUnwrap(DocumentViewSpecial.parse("ps:SDict begin [/Page 1 /View [/FitH " + number + "] /DOCVIEW pdfmark end", at: point))
            let payload = try XCTUnwrap(original.value).dviPayload(pageCount: 1)
            let decoded = try XCTUnwrap(DocumentViewSpecial.parse(payload, at: point))
            XCTAssertEqual(original.value, decoded.value)
            XCTAssertFalse(payload.contains("e-"))
        }
    }

    func testTinyNonzeroAndExcessPrecisionHaveExplicitDiagnostics() throws {
        for number in [".000000001", "-.00000123456789", "." + String(repeating: "0", count: 44) + "1"] {
            XCTAssertThrowsError(try DocumentViewSpecial.parse("ps:SDict begin [/Page 1 /View [/FitH " + number + "] /DOCVIEW pdfmark end", at: point)) {
                XCTAssertTrue(String(describing: $0).contains("small nonzero coordinates"))
            }
        }
        for number in ["1.0000000596046447753906250000000001", "1.0000000596046447753906249999999999", ".123456789123456789"] {
            XCTAssertThrowsError(try DocumentViewSpecial.parse("ps:SDict begin [/Page 1 /View [/FitH " + number + "] /DOCVIEW pdfmark end", at: point)) {
                XCTAssertTrue(String(describing: $0).contains("decimal precision"))
            }
        }
    }

    func testInvalidDecodedDestinationCannotReachDVI() throws {
        var document = try compile("baseline")
        document.documentView = DocumentView(pageMode: nil, destination: .init(page: 1, kind: .fitH, parameters: [.infinity]))
        XCTAssertThrowsError(try document.classicDVI())
        document.documentView = DocumentView(pageMode: nil, destination: .init(page: 3, kind: .fit, parameters: []))
        XCTAssertThrowsError(try document.classicDVI())
        document.documentView = DocumentView(pageMode: nil, destination: .init(page: 1, kind: .fitH, parameters: [0.123456789123456789]))
        XCTAssertThrowsError(try document.classicDVI())
        document.documentView = DocumentView(pageMode: nil, destination: .init(page: 1, kind: .fitH, parameters: [0.000001]))
        XCTAssertThrowsError(try document.classicDVI())
    }
}
