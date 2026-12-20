import Foundation
import XCTest
@testable import BarenCore

final class PageResponseJSONTests: XCTestCase {
    private struct Response: Encodable {
        let ok: Bool
        var document: PageDocument?
        var auxiliary: AuxiliaryOutput?
        var dvi: Data?
        var error: String?
    }

    private func check(_ response: Response, file: StaticString = #filePath, line: UInt = #line) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let expected = try encoder.encode(response)
        let parts = try PageResponseJSON().encode(response)
        let actual = parts.reduce(into: Data()) { $0.append($1) }
        XCTAssertEqual(actual, expected, file: file, line: line)
    }

    func testBatchesAndOptionalPageFieldsMatchUnsplitFoundationBytes() throws {
        let tex = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent\pdfliteral{q 0 0 1 1 re f Q}X\end{document}"#
        let result = try Baren.compileProject(entry: "a.tex", files: ["a.tex": tex],
                                              fontProfile: .computerModern, engineProfile: .pdfTeX)
        let first = try XCTUnwrap(result.document.pages.first)
        let path = try XCTUnwrap(first.paths?.first)
        let glyph = try XCTUnwrap(first.runs.first)
        let blank = BarenPage(widthSP: first.widthSP, heightSP: first.heightSP)
        try check(Response(ok: true, document: result.document, auxiliary: result.auxiliary))
        for count in [0, 1, 255, 256, 257, 512, 513] {
            var page = blank
            page.paths = Array(repeating: path, count: count)
            page.runs = Array(repeating: glyph, count: count)
            page.rules = Array(repeating: PageRule(xSP: 1, ySP: 0, widthSP: 7, heightSP: 6), count: count)
            page.paintOrder = (0..<count).map { PaintStep(kind: "rule", index: $0) }
            var doc = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: [page, blank],
                                   inputs: ["a.tex"], messages: [#"日本語 "pages":[] / "paths":[] \ "#])
            let image = PageRaster(pixelWidth: 1, pixelHeight: 1, png: Data([1, 2, 255]))
            doc.rasterImages = ["png2": image, "png10": image]
            doc.pdfGenerateUnicode = 0
            doc.pdfXYZDestinations = true
            try check(Response(ok: true, document: doc, auxiliary: result.auxiliary))
        }
    }

    #if !os(WASI)
    func testUnresolvedPatternStopsBeforeStagingPages() throws {
        for reference in [HatchReference.pdf(1), .dvips(2)] {
            var page = BarenPage(widthSP: 65536, heightSP: 65536)
            page.pendingHatches[0] = reference
            let document = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: [page],
                                        inputs: [], messages: [])
            XCTAssertThrowsError(try Baren.buildHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                      bitmapOrigin: .metafont) { _ in XCTFail("Unexpected write") }) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Unresolved hatch fill in output document")
            }
        }
    }
    #endif

    func testEmptyDocumentAndNonPageCommandsMatchFoundation() throws {
        let empty = PageDocument(version: 1, units: "sp", producer: "baren-swift",
                                 pages: [], inputs: [], messages: [], rasterImages: [:])
        try check(Response(ok: true, document: empty))
        try check(Response(ok: true, dvi: Data([0, 1, 2, 254, 255])))
        try check(Response(ok: false, error: "入力 / a\nb"))
    }

    func testUnrecognizedEnvelopeCannotDropNestedFields() {
        struct Nested: Encodable {
            enum Key: CodingKey { case ok, other }
            func encode(to encoder: Encoder) throws {
                var box = encoder.container(keyedBy: Key.self)
                try box.encode(true, forKey: .ok)
                var values = box.nestedUnkeyedContainer(forKey: .other)
                try values.encode("must not disappear")
            }
        }
        XCTAssertThrowsError(try PageResponseJSON().encode(Nested()))
    }
}
