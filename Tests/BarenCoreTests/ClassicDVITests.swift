import XCTest
@testable import BarenCore

final class ClassicDVITests: XCTestCase {
    func testClassicDVIOutputRequiresAnExplicitDVIProfileAndTeXFonts() throws {
        for engine in [BarenEngineProfile.dvi, .pTeX, .upTeX] {
            XCTAssertNoThrow(try engine.validateClassicDVIOutput(fontProfile: .computerModern))
            XCTAssertThrowsError(try engine.validateClassicDVIOutput(fontProfile: .bundled))
        }
        for engine in [BarenEngineProfile.standard, .pdfTeX] {
            XCTAssertThrowsError(try engine.validateClassicDVIOutput(fontProfile: .computerModern))
        }
    }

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

    private func japaneseDocument(_ body: String, font: String = "upjisr-h",
                                  profile: BarenEngineProfile = .upTeX) throws -> PageDocument {
        let input = #"\jfont\j=\#(font) at 10pt \j\hbox{\#(body)}\end"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                 fontProfile: .computerModern, engineProfile: profile)
    }

    func testHorizontalJapaneseFontsShipTheirJISOrUnicodeSet2Codes() throws {
        let up = try japaneseDocument("日本")
        let p = try japaneseDocument("日本", font: "min10", profile: .pTeX)
        let unicode = try up.classicDVI(), jis = try p.classicDVI()
        XCTAssertNotNil(unicode.range(of: Data([129, 0x65, 0xe5, 129, 0x67, 0x2c])))
        XCTAssertNotNil(jis.range(of: Data([129, 0x46, 0x7c, 129, 0x4b, 0x5c])))
        XCTAssertNotNil(unicode.range(of: Data([0, 8] + Array("upjisr-h".utf8))))
        XCTAssertNotNil(jis.range(of: Data([0, 5] + Array("min10".utf8))))
        XCTAssertNil(jis.range(of: Data("upjisr-h".utf8)))
        let low = try japaneseDocument("§").classicDVI()
        XCTAssertNotNil(low.range(of: Data([129, 0, 167])))
    }

    func testJapaneseDVIKeepsTheVFOriginAndJFMAdvance() throws {
        let document = try japaneseDocument("（日", font: "upjisg-h")
        let runs = try XCTUnwrap(document.pages.first?.runs)
        XCTAssertEqual(runs.first?.inkOffsetSP, -327680)
        XCTAssertEqual(runs.first?.advanceSP, 327680)
        // An incorrect shift to the ink origin would require a right move.
        let data = try document.classicDVI()
        XCTAssertNotNil(data.range(of: Data([129, 0xff, 0x08, 129, 0x65, 0xe5])))
    }

    func testJapaneseDVIRefusesUnverifiedFontsAndInconsistentCharacters() throws {
        let doc = try japaneseDocument("日", font: "jisg", profile: .pTeX)
        func encode(_ mutate: (inout GlyphRun) -> Void) throws {
            var page = try XCTUnwrap(doc.pages.first)
            var run = try XCTUnwrap(page.runs.first)
            mutate(&run)
            page.runs[0] = run
            let result = PageDocument(version: doc.version, units: doc.units, producer: doc.producer,
                                      pages: [page], inputs: doc.inputs, messages: doc.messages)
            _ = try result.classicDVI()
        }
        XCTAssertThrowsError(try encode { $0.japaneseFont = "unknown" })
        XCTAssertThrowsError(try encode { $0.japaneseFont = "jisg-v" })
        XCTAssertThrowsError(try encode { $0.japaneseDVICharacter = 0x65e5 })
        XCTAssertThrowsError(try encode { $0.japaneseDVICharacter = nil })
        XCTAssertThrowsError(try encode { $0.texSlot = 65 })
        XCTAssertThrowsError(try encode { $0.inkOffsetSP = nil })
        XCTAssertThrowsError(try encode { $0.quarterTurns = .left })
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
        let transform = "gsave currentpoint translate Resolution 72 div VResolution 72 div scale DVImag dup scale"
        XCTAssertEqual(encoded.components(separatedBy: transform).count - 1, 3)
        XCTAssertTrue(encoded.contains("transform matrix defaultmatrix itransform null] /DEST pdfmark grestore"))
        XCTAssertTrue(encoded.contains("sub 72 sub] /Border [0 0 0]"))
        XCTAssertFalse(encoded.contains("gsave initmatrix"))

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

    func testPSNFSSLinksKeepTheOriginalDVITypefaceAndBox() throws {
        // pdfTeX DVI, original ptmr7t at 11pt and pplri8t at 13.7pt:
        // g has W/H/D = 360448/328006/156068 and 448921/448017/247794 sp.
        // In particular neither depth is zero and the two g boxes differ.
        let source = #"""
        \documentclass{baren}
        \font\timesface=ptmr7t at 11pt
        \font\palface=pplri8t at 13.7pt
        \pagestyle{empty}
        \begin{document}\noindent
        {\timesface\href{https://example.org/times}{g}}\kern20pt{\palface\href{https://example.org/palatino}{g}}\kern20pt g
        \end{document}
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.runs.map(\.texFont), ["ptmr7t", "pplri8t", "cmr10"])
        XCTAssertEqual(page.runs.map(\.texSlot), [103, 103, 103])
        XCTAssertEqual(page.runs.map(\.sizeSP), [720_896, 897_843, 655_360])
        XCTAssertEqual(page.runs.map(\.advanceSP), [360_448, 448_921, 327_681])
        XCTAssertEqual(page.runs.map(\.link), ["https://example.org/times", "https://example.org/palatino", nil])

        let dvi = try document.classicDVI()
        let payload = String(decoding: dvi, as: UTF8.self)
        // Font definitions retain the virtual names, checksums, actual and design sizes.
        let times = Data([243, 0, 6, 51, 123, 217, 0, 11, 0, 0, 0, 10, 0, 0, 0, 6] + Array("ptmr7t".utf8))
        let palatino = Data([243, 1, 142, 89, 135, 215, 0, 13, 179, 51, 0, 10, 0, 0, 0, 7] + Array("pplri8t".utf8))
        XCTAssertNotNil(dvi.range(of: times))
        XCTAssertNotNil(dvi.range(of: palatino))
        XCTAssertEqual(payload.components(separatedBy: "/ANN pdfmark").count - 1, 2)
        // Use the original TeX boxes, and the writer's one-inch driver origin.
        XCTAssertTrue(payload.contains("/Rect [24.90660 72 sub 219.17808 171.97369 sub 72 sub 30.38605 72 sub 219.17808 179.33248 sub 72 sub] /Border [0 0 0] /Action << /Subtype /URI /URI <68747470733a2f2f6578616d706c652e6f72672f74696d6573>"))
        XCTAssertTrue(payload.contains("/Rect [50.31133 72 sub 219.17808 170.57929 sub 72 sub 57.13573 72 sub 219.17808 181.15686 sub 72 sub] /Border [0 0 0] /Action << /Subtype /URI /URI <68747470733a2f2f6578616d706c652e6f72672f70616c6174696e6f>"))

        // A physical 8r face and an out-of-range OT1 slot must not borrow a
        // width or outline from the supported Times virtual face.
        let invalidSlots: [(String, UInt8)] = [("ptmr8r", 103), ("ptmr7t", 255)]
        for (font, slot) in invalidSlots {
            var changed = page
            changed.runs[0].texFont = font
            changed.runs[0].texSlot = slot
            let invalid = PageDocument(version: document.version, units: document.units, producer: document.producer,
                                       pages: [changed], inputs: document.inputs, messages: document.messages)
            XCTAssertThrowsError(try invalid.classicDVI()) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Classic DVI: missing linked glyph metrics in " + font)
            }
        }
    }
}
