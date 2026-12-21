import Foundation
import XCTest
@testable import BarenCore

final class PageDocumentExportTests: XCTestCase {
    private func sample() throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}AV\end{document}"#
        ], fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testCurrentDocumentRoundTripsThroughThePublicExporters() throws {
        let source = try sample()
        let json = try Baren.json(source)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: json)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.units, "sp")
        XCTAssertEqual(try Baren.json(decoded), json)
        XCTAssertEqual(try decoded.classicDVI(), try source.classicDVI())
        XCTAssertTrue(try Baren.html(decoded).contains(#"id="baren-document""#))
    }

    func testStagedJSONMatchesStandaloneExportsAndEscapesScriptEnd() throws {
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Baren.json(sample())) as? [String: Any])
        let marker = "組版🌿</script><script>__BAREN_RENDERER__</script>"
            + "__BAREN_FONT_DATA____BAREN_PAGE_JSON__\\u003c<<\u{0301}末尾<"
        fields["pdfMetadataXML"] = marker
        let document = try JSONDecoder().decode(PageDocument.self, from: JSONSerialization.data(withJSONObject: fields))
        let expected = try Baren.json(document)
        var writes = [Data]()
        let html = try Baren.buildHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                       bitmapOrigin: .dvipdfmx) { writes.append($0) }
        XCTAssertEqual(writes, [expected])
        XCTAssertEqual(html, try Baren.html(document, bitmapOrigin: .dvipdfmx))
        XCTAssertFalse(html.contains(marker))
        let open = try XCTUnwrap(html.range(of: #"data-bitmap-origin="dvipdfmx">"#))
        let close = try XCTUnwrap(html.range(of: "</script>", range: open.upperBound..<html.endIndex))
        let payload = String(html[open.upperBound..<close.lowerBound])
        XCTAssertFalse(payload.utf8.contains(0x3c))
        XCTAssertEqual(payload, String(decoding: expected, as: UTF8.self)
            .replacingOccurrences(of: "<", with: "\\u003c", options: .literal))
        let restored = try JSONDecoder().decode(PageDocument.self, from: Data(payload.utf8))
        XCTAssertEqual(restored.pdfMetadataXML, marker)
        XCTAssertEqual(try Baren.json(restored), expected)
    }

    func testChunkedHTMLKeepsScalarsAndEscapedScriptText() throws {
        let slot = "__BAREN_PAGE_JSON__"
        let prefix = "前__ASSET__"
        let field = #"🌿</script>__ASSET__\u003c"# + "<\u{0301}" + String(repeating: "<", count: 65_539)
        for offset in 0...3 {
            let head = String(repeating: "a", count: 65_535 - offset)
            let json = "\"" + head + field + "\""
            let value = try PreparedPageHTML(template: prefix + slot + "後", values: ["__ASSET__": slot],
                                             pages: Data(json.utf8))
            let reference = "前" + slot + json.replacingOccurrences(of: "<", with: "\\u003c", options: .literal) + "後"
            var file = Data()
            var calls = 0
            try value.write { part in
                calls += 1
                XCTAssertLessThanOrEqual(part.count, 6 * 65_536)
                XCTAssertNotNil(String(data: part, encoding: .utf8))
                file.append(part)
            }
            XCTAssertGreaterThanOrEqual(calls, 5)
            XCTAssertEqual(file, Data(reference.utf8))
            XCTAssertEqual(Data(try value.string().utf8), file)
        }
    }

    func testChunkedHTMLPropagatesWriteFailureAndValidatesTemplate() throws {
        let slot = "__BAREN_PAGE_JSON__"
        let data = Data(("\"" + String(repeating: "a", count: 200_000) + "\"").utf8)
        let value = try PreparedPageHTML(template: "head" + slot + "tail", values: [:], pages: data)
        enum Failure: Error { case stopped }
        var calls = 0
        XCTAssertThrowsError(try value.write { _ in
            calls += 1
            if calls == 3 { throw Failure.stopped }
        }) { XCTAssertEqual($0 as? Failure, .stopped) }
        XCTAssertEqual(calls, 3)
        for invalid in ["missing", slot + slot] {
            XCTAssertThrowsError(try PreparedPageHTML(template: invalid, values: [:], pages: data))
        }
        XCTAssertThrowsError(try PreparedPageHTML(template: slot, values: [slot: "reserved"], pages: data))
        XCTAssertThrowsError(try PreparedPageHTML(template: slot, values: ["PAGE_JSON": ""], pages: data))
    }

    func testStagingFailureStopsBeforeHTML() throws {
        enum Failure: Error { case write }
        var writes = 0
        XCTAssertThrowsError(try Baren.buildHTML(sample(), psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                  bitmapOrigin: .metafont) { _ in
            writes += 1
            throw Failure.write
        }) { XCTAssertEqual($0 as? Failure, .write) }
        XCTAssertEqual(writes, 1)
    }

    func testUnsupportedPageHeadersAreNotReexportedAsKnownGeometry() throws {
        let bytes = try Baren.json(sample())
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for (version, units) in [(2, "sp"), (0, "sp"), (1, "bp"), (1, "SP")] {
            fields["version"] = version
            fields["units"] = units
            let data = try JSONSerialization.data(withJSONObject: fields)
            let decoded = try JSONDecoder().decode(PageDocument.self, from: data)
            func check(_ error: Error) {
                XCTAssertEqual((error as? BarenError)?.description,
                               "Unsupported Baren page document: expected version 1 and units sp")
            }
            XCTAssertThrowsError(try Baren.json(decoded), "\(version)/\(units)", check)
            XCTAssertThrowsError(try Baren.html(decoded), "\(version)/\(units)", check)
            XCTAssertThrowsError(try Baren.buildHTML(decoded, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                      bitmapOrigin: .metafont) { _ in XCTFail("Unexpected write") },
                                 "staged export", check)
            XCTAssertThrowsError(try decoded.classicDVI(), "\(version)/\(units)", check)
        }
    }
}
