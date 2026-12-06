import XCTest
@testable import BarenCore

final class ClassicDVITests: XCTestCase {
    func testExplicitClassicProfileAndLegacyDefault() throws {
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: .latex), .dvi)
        XCTAssertEqual(try BarenEngineProfile.resolve(latexEngine: nil), .standard)
        XCTAssertThrowsError(try BarenEngineProfile.resolve(latexEngine: .latex, engineProfile: .standard))
    }

    func testTS1FontHeaderAndNaturalWidthsMatchPinnedECMetrics() throws {
        // Original tcrm0800.tfm: checksum 477660349, design 8pt.
        XCTAssertEqual(TextCompanion.dviHeaders["tcrm0800"]?.checksum, 477660349)
        XCTAssertEqual(TextCompanion.dviHeaders["tcrm0800"]?.designSizeSP, 524288)
        XCTAssertEqual(try TextCompanion.physicalWidth(of: 176, in: "tcrm0800", at: 524288), 185640)
        XCTAssertEqual(try TextCompanion.physicalWidth(of: 36, in: "tcrm0800", at: 524288), 278460)
        XCTAssertEqual(try TextCompanion.physicalWidth(of: 176, in: "tcti1095", at: 717619), 254781)
        XCTAssertNil(try TextCompanion.physicalWidth(of: 176, in: "tcrm0801", at: 524288))
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\fontsize{8}{10}\selectfont\textdegree\textdollar A\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let data = try document.classicDVI()
        let header = Data([243, 0, 28, 120, 132, 189, 0, 8, 0, 0, 0, 8, 0, 0, 0, 8] + Array("tcrm0800".utf8))
        XCTAssertNotNil(data.range(of: header))
        // Width absence is a diagnostic, not a zero-width successful glyph.
        XCTAssertNil(try TextCompanion.physicalWidth(of: 255, in: "tcrm0800", at: 524288))
    }

    func testDVIEncodingPreservesPaintOrderAndRejectsRecordsItCannotRepresent() throws {
        let input = #"\documentclass{baren}\begin{document}ABC\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let data = try document.classicDVI()
        XCTAssertEqual(Array(data.prefix(2)), [247, 2])
        XCTAssertEqual(Array(data.suffix(4)), [223, 223, 223, 223])
        XCTAssertEqual(data.count % 4, 0)

        var page = try XCTUnwrap(document.pages.first)
        func encode(_ changed: BarenPage) throws {
            let data = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                    pages: [changed], inputs: document.inputs, messages: document.messages)
            _ = try data.classicDVI()
        }
        let run = PaintStep(kind: "run", index: 0)
        page.paintOrder = [run, run]
        XCTAssertThrowsError(try encode(page))
        page.paintOrder = [PaintStep(kind: "run", index: Int.max)]
        XCTAssertThrowsError(try encode(page))
        page.paintOrder = []
        XCTAssertThrowsError(try encode(page))
        page.paintOrder = nil
        page.anchors = [PageAnchor(id: "destination", xSP: 0, ySP: 0)]
        XCTAssertNoThrow(try encode(page))
        page.anchors = [PageAnchor(id: "", xSP: 0, ySP: 0)]
        XCTAssertThrowsError(try encode(page))
        page.anchors = [PageAnchor(id: "same", xSP: 0, ySP: 0), PageAnchor(id: "same", xSP: 1, ySP: 1)]
        XCTAssertThrowsError(try encode(page))
        page.anchors = [PageAnchor(id: "destination", xSP: Int64.max, ySP: 0)]
        XCTAssertThrowsError(try encode(page))
    }

    func testNamedDestinationsAndLinksAreEncodedAsData() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\hypertarget{page:one}{First}\par\newpage\noindent\hyperlink{page:one}{Back} \href{https://example.org/a?x=(1)}{Web} X\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let encoded = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "/DEST pdfmark").count - 1, 1)
        XCTAssertEqual(encoded.components(separatedBy: "/ANN pdfmark").count - 1, 2)
        XCTAssertTrue(encoded.contains("/Dest <706167653a6f6e65>"))
        XCTAssertTrue(encoded.contains("/URI <68747470733a2f2f6578616d706c652e6f72672f613f783d283129>"))
        XCTAssertFalse(encoded.contains("https://example.org"))
        XCTAssertTrue(encoded.contains("gsave initmatrix"))

        var page = try XCTUnwrap(document.pages.first)
        page.anchors = [PageAnchor(id: ") /BadName (\\\n日本", xSP: 72 * 65_536, ySP: 100 * 65_536)]
        let changed = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                   pages: [page], inputs: document.inputs, messages: document.messages)
        let hostile = String(decoding: try changed.classicDVI(), as: UTF8.self)
        XCTAssertFalse(hostile.contains("/BadName"))
        XCTAssertTrue(hostile.contains("/Dest <29202f4261644e616d6520285c0ae697a5e69cac>"))
    }

    func testLinkedTS1UsesPinnedHeightAndDepth() throws {
        let dimensions = try XCTUnwrap(TextCompanion.physicalDimensions(of: 176, in: "tcrm0800", at: 524288))
        let glyph = try TextCompanion.glyph(TextCompanion.named["textdegree"]!, face: .regular, at: 524288)
        XCTAssertEqual(dimensions.0, glyph.width)
        XCTAssertEqual(dimensions.1, glyph.height)
        XCTAssertEqual(dimensions.2, glyph.depth)
        let source = #"\documentclass{baren}\begin{document}\textdegree\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        var page = try XCTUnwrap(document.pages.first)
        let original = try XCTUnwrap(page.runs.first)
        var linked = GlyphRun(text: original.text, xSP: original.xSP, ySP: original.ySP,
                              sizeSP: original.sizeSP, advanceSP: original.advanceSP,
                              role: original.role, link: "https://example.org", source: original.source)
        linked.texFont = original.texFont; linked.texSlot = original.texSlot
        page.runs[0] = linked
        let changed = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                   pages: [page], inputs: document.inputs, messages: document.messages)
        XCTAssertTrue(String(decoding: try changed.classicDVI(), as: UTF8.self).contains("/ANN pdfmark"))
    }

    func testSeparateLinksToSameURLDoNotTurnTheInterveningGapIntoALink() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent\href{https://example.org}{One two}\hskip40pt\href{https://example.org}{Three}\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let encoded = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "/ANN pdfmark").count - 1, 2)
    }

    func testRepeatedLinkMacroDoesNotLinkTheLargeGapBetweenCalls() throws {
        let source = #"\documentclass{baren}\pagestyle{empty}\def\linked{\href{https://example.org}{One two}}\begin{document}\noindent\linked\hskip40pt\linked\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let encoded = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(encoded.components(separatedBy: "/ANN pdfmark").count - 1, 2)
    }
}
