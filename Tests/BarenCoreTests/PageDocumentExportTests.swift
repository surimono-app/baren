import Foundation
import XCTest
@testable import BarenCore

final class PageDocumentExportTests: XCTestCase {
    private func sample() throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}AV\end{document}"#
        ], fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testEmbeddedPaperCanAvoidDuplicateGlyphMetadataWithoutChangingTheDocument() throws {
        let document = try sample()
        let original = try Baren.json(document)
        let flag = #" data-baren-glyph-metadata="off""#
        for origin in [BarenBitmapOrigin.metafont, .dvipdfmx] {
            let ordinary = try Baren.html(document, bitmapOrigin: origin)
            XCTAssertFalse(ordinary.contains(flag))
            var staged = Data()
            let embedded = try Baren.prepareHTML(document, psnfssMath: nil, newTX: nil,
                                                psnfssTimes: nil, bitmapOrigin: origin, glyphMetadata: false) {
                for part in $0 { staged.append(part) }
            }.string()
            XCTAssertEqual(staged, original)
            let display = try Baren.prepareHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                               bitmapOrigin: origin, glyphMetadata: false, writePages: nil).string()
            XCTAssertEqual(display, embedded)
            XCTAssertEqual(embedded.components(separatedBy: flag).count, 2)
            XCTAssertEqual(embedded.replacingOccurrences(of: flag, with: ""), ordinary)
            XCTAssertTrue(embedded.contains(#"id="baren-document""#))
            XCTAssertTrue(embedded.contains(#"<main id="pages" data-baren-glyph-metadata="off">"#))
            let decoded = try JSONDecoder().decode(PageDocument.self, from: staged)
            XCTAssertEqual(decoded.pages.first?.runs.first?.source?.file, "main.tex")
        }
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

    func testPageFragmentsMatchJSONAndHTMLAcrossTheParallelThreshold() throws {
        for (count, runs) in [(3, 513), (4, 1024), (7, 1025)] {
            var pages = (0..<count).map { BarenPage(widthSP: 700 + Int64($0), heightSP: 900) }
            pages[count - 1].runs = (0..<runs).map { index in
                GlyphRun(text: "組\(index)🌿<", xSP: Int64(index), ySP: 5,
                         sizeSP: 10, advanceSP: 10, role: "text", link: nil, source: nil)
            }
            var document = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: pages,
                                        inputs: ["紙.tex"], messages: [])
            document.pdfMetadataXML = String(repeating: "字", count: 21845) + "🌿</script>"
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let bytes = try encoder.encode(document)
            var calls = 0
            let markup = try Baren.prepareHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                                bitmapOrigin: .dvipdfmx) { parts in
                calls += 1
                #if compiler(>=6.0) && canImport(Synchronization)
                if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *), count >= 4 {
                    let lastPage = try encoder.encode(pages[count - 1])
                    XCTAssertEqual(parts.contains(lastPage), runs <= 1024)
                }
                #endif
                XCTAssertTrue(parts.allSatisfy { String(data: $0, encoding: .utf8) != nil })
                XCTAssertEqual(parts.reduce(into: Data()) { $0.append($1) }, bytes)
            }
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(try Baren.json(document), bytes)
            var staged = Data()
            try markup.write { staged.append($0) }
            let expected = try Baren.html(document, bitmapOrigin: .dvipdfmx)
            XCTAssertEqual(staged, Data(expected.utf8))
            let open = try XCTUnwrap(expected.range(of: #"data-bitmap-origin="dvipdfmx">"#))
            let close = try XCTUnwrap(expected.range(of: "</script>", range: open.upperBound..<expected.endIndex))
            let embedded = expected[open.upperBound..<close.lowerBound]
            let escaped = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c", options: .literal)
            XCTAssertTrue(embedded.utf8.elementsEqual(escaped.utf8))
        }
    }

    func testCancelledHTMLStopsBetweenJSONFragmentsAndBeforeTheFooter() async throws {
        let pages = (1...4).map { BarenPage(widthSP: Int64($0), heightSP: 900) }
        let document = PageDocument(version: 1, units: "sp", producer: "baren-swift", pages: pages,
                                    inputs: ["paper.tex"], messages: [])
        let markup = try Baren.prepareHTML(document, psnfssMath: nil, newTX: nil, psnfssTimes: nil,
                                           bitmapOrigin: .metafont, writePages: nil)
        var emissions = 0
        try markup.write { _ in emissions += 1 }
        // The prefix and footer surround one or more complete JSON fragments.
        #if compiler(>=6.0) && canImport(Synchronization)
        if #available(macOS 15, iOS 18, watchOS 11, tvOS 18, visionOS 2, *) {
            XCTAssertGreaterThan(emissions, 3)
        }
        #endif
        for stop in [1, 2, emissions - 1] {
            let task = Task {
                var count = 0
                do {
                    try markup.write { _ in
                        count += 1
                        if count == stop { withUnsafeCurrentTask { $0?.cancel() } }
                    }
                    XCTFail("Published output after cancellation")
                } catch is CancellationError {}
                XCTAssertEqual(count, stop)
            }
            try await task.value
        }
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
