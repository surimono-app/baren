import Foundation
import XCTest
@testable import BarenCore

final class EmptyCatalogPutTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/empty-catalog-put")
    private let point = SourcePoint(file: "main.tex", line: 3, column: 7)

    private func compile(_ name: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let original = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
            fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    func testShippedDeclarationsAndCatalogFollowFrozenOriginalObservations() throws {
        let frozen = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        let cases = frozen["cases"] as! [String: [String: Any]]
        for (name, expected) in cases.sorted(by: { $0.key < $1.key }) {
            let stem = String(name.dropLast(4))
            if expected["supported"] as! Bool {
                let document = try compile(stem)
                XCTAssertEqual(document.pages.count, expected["referencePages"] as? Int, name)
                XCTAssertEqual(document.dviEmptyCatalogPuts ?? [], expected["referencePUTPages"] as! [Int], name)
                let encoded = try JSONSerialization.jsonObject(with: Baren.json(document)) as! [String: Any]
                XCTAssertEqual(encoded["documentView"] as? NSDictionary, expected["referenceDocumentView"] as? NSDictionary, name)
                XCTAssertTrue(document.pages.allSatisfy { $0.rules.isEmpty }, name)
            } else {
                XCTAssertThrowsError(try compile(stem), name) {
                    XCTAssertTrue(String(describing: $0).contains(expected["diagnostic"] as! String), "\(name): \($0)")
                }
            }
        }
    }

    func testCopyAcrossPagesPreservesCanonicalDVIAndJSONHTMLReaderMetadata() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12), textScalePercent: 137)
        let document = try compile("copy-across-pages", reader: reader)
        let encoded = try Baren.json(document)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: encoded)
        XCTAssertEqual(decoded.dviEmptyCatalogPuts, [1, 2])
        XCTAssertTrue(try Baren.html(document).contains("\"dviEmptyCatalogPuts\""))
        let dvi = String(decoding: try decoded.classicDVI(), as: UTF8.self)
        XCTAssertEqual(dvi.components(separatedBy: EmptyCatalogPut.payload).count - 1, 2)
        XCTAssertNil(try compile("discarded").dviEmptyCatalogPuts)
        XCTAssertNil(try compile("stored-unused").dviEmptyCatalogPuts)
    }

    func testEmptyUpdatePreservesBothEarlierAndLaterDocumentView() throws {
        let before = try compile("before-docview"), after = try compile("after-docview")
        XCTAssertEqual(before.documentView, after.documentView)
        XCTAssertEqual(before.dviEmptyCatalogPuts, after.dviEmptyCatalogPuts)
        let partial = try compile("partial-docview")
        XCTAssertEqual(partial.documentView?.pageMode, .useThumbs)
        XCTAssertEqual(partial.documentView?.destination?.page, 2)
        XCTAssertEqual(partial.documentView?.destination?.kind, .fitV)
        XCTAssertEqual(partial.documentView?.destination?.parameters, [30])
        XCTAssertEqual(partial.dviEmptyCatalogPuts, [1, 2])
    }

    func testPDFTeXProfileIgnoresAcceptedRawPostScript() throws {
        for name in ["exact", "copy-consume", "copy-across-pages", "after-docview", "partial-docview"] {
            let document = try compile(name, profile: .standard)
            XCTAssertNil(document.documentView, name)
            XCTAssertNil(document.dviEmptyCatalogPuts, name)
            XCTAssertTrue(document.pages.allSatisfy { $0.rules.isEmpty }, name)
        }
    }

    func testEmptyUpdateDoesNotChangePaintedGeometry() throws {
        let baseline = try compile("baseline"), updated = try compile("exact")
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.xSP), updated.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.ySP), updated.pages.flatMap(\.runs).map(\.ySP))
        XCTAssertEqual(baseline.pages.flatMap(\.runs).map(\.advanceSP), updated.pages.flatMap(\.runs).map(\.advanceSP))
    }

    func testOnlyLiteralEmptyCatalogGrammarAndASCIIWhitespaceAreAccepted() throws {
        for payload in [EmptyCatalogPut.payload, "ps:SDict begin[{Catalog}<<>>/PUT pdfmark end",
                        "\tps:SDict\nbegin\r[\u{b}{\u{c}Catalog } << >> /PUT pdfmark end\t"] {
            let special = try XCTUnwrap(DocumentViewSpecial.parseEmptyCatalogPut(payload, at: point))
            XCTAssertEqual(special.operation, .emptyCatalogPut)
            XCTAssertNil(special.value)
            XCTAssertEqual(special.source, point)
        }
        for payload in ["ps: arbitrary code", "ps:SDict begin [/PageMode /UseNone /DOCVIEW pdfmark end", "header=test.pro"] {
            XCTAssertNil(try DocumentViewSpecial.parseEmptyCatalogPut(payload, at: point))
        }
    }

    func testNonemptyObjectsActionsUnknownPUTAndExtraProgramsAreRejected() throws {
        let bodies = ["{Catalog}<< /PageMode /UseNone >>", "{Catalog}<< /Lang (en) >>", "{ThisPage}<<>>",
                      "{Catalog}<< /OpenAction << /S /JavaScript /JS (alert) >> >>",
                      "{Catalog}<< /OpenAction << /S /Launch /F (file) >> >>", "{Catalog}<<>> readonly",
                      "{Catalog} dup pop <<>>", "{Catalog}<< /AA <<>> >>", "{Catalog}<<>> 1", "{Catalog}",
                      "{Catalog}< < > >", "{Catalog}<<>>%comment\n", "{Catalog}<<>>\u{a0}", "{Catalog}<<>>\0"]
        for body in bodies {
            XCTAssertThrowsError(try DocumentViewSpecial.parseEmptyCatalogPut("ps:SDict begin [ " + body + " /PUT pdfmark end", at: point), body)
        }
        for payload in [EmptyCatalogPut.payload + " 1 pop", "ps:SDict begin [{Catalog}<<>> /PUTX pdfmark end",
                        "ps:SDict begin [{Catalog}<<>> /PUTpdfmark end", "ps:SDict begin [{Catalog}<<>> /PUT pdfmarkend",
                        "ps:SDict begin [ " + String(repeating: " ", count: 4096) + "{Catalog}<<>> /PUT pdfmark end"] {
            XCTAssertThrowsError(try DocumentViewSpecial.parseEmptyCatalogPut(payload, at: point), payload)
        }
    }

    func testDeclarationBudgetIsAppliedToShippedCopies() throws {
        let body = #"\documentclass{probe}\begin{document}\setbox0=\hbox{\special{"# + EmptyCatalogPut.payload + "}}"
            + String(repeating: #"\copy0"#, count: EmptyCatalogPut.maximumDeclarations + 1) + #"X\end{document}"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": body, "probe.cls": ""],
                                                     fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Empty Catalog PUT declaration limit exceeded"))
        }
    }

    func testMalformedDecodedDeclarationPagesCannotReachDVI() throws {
        var document = try compile("baseline")
        for pages in [[0], [-1], [3], [2, 1], Array(repeating: 1, count: 1025)] {
            document.dviEmptyCatalogPuts = pages
            XCTAssertThrowsError(try document.classicDVI(), String(describing: pages.prefix(4)))
        }
        document.dviEmptyCatalogPuts = Array(repeating: 1, count: 1024)
        XCTAssertNoThrow(try document.classicDVI())
    }
}
