import XCTest
@testable import BarenCore

final class ExpandedGlyphOutputTests: XCTestCase {
    private func sample(_ scale: Int64?, width: Int64, frame: ReaderPageFrame? = nil) -> PageDocument {
        let glyph = GlyphRun(text: "A", xSP: PageCoordinateOrigin.physicalOneInchSP,
                             ySP: PageCoordinateOrigin.physicalOneInchSP,
                             sizeSP: 655_360, advanceSP: width, role: "body", link: nil, source: nil,
                             texFont: "cmr10", texSlot: 65, horizontalPermille: scale)
        let page = BarenPage(widthSP: frame?.logicalWidth ?? 30_000_000,
                             heightSP: frame?.logicalHeight ?? 45_000_000,
                             runs: [glyph, glyph.offset(byX: width, y: 0)])
        return PageDocument(version: 1, units: "sp", producer: "baren", pages: [page], inputs: [], messages: [])
    }

    // pdfTeX, cmr10 AV at +/-4300 sp from its natural width. The box
    // is packed once. Its glyphs keep the original scale inside math.
    func testPackedTextRetainsExpansionWhenNestedInMath() throws {
        for (width, scale, advance) in [(914_523, 1005, 493_979), (905_923, 995, 489_063)] {
            let input = #"""
            \font\body=cmr10\body
            \pdffontexpand\body 20 20 1 autoexpand\relax
            \pdfadjustspacing=2 \parindent=0pt
            \setbox0=\vbox{\hsize=\#(width)sp \parfillskip=0pt \noindent AV\par}
            \pdfadjustspacing=0\noindent
            \copy0 $\copy0$ $\vcenter{\copy0}$ $\hbox{\copy0}$ $ {\box0\over X}$\par\bye
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                        fontProfile: .computerModern, engineProfile: .pdfTeX)
            let runs = doc.pages.flatMap(\.runs).filter { $0.text == "A" || $0.text == "V" }
            XCTAssertEqual(runs.map(\.text).joined(), "AVAVAVAVAV")
            XCTAssertEqual(runs.compactMap(\.horizontalPermille), Array(repeating: Int64(scale), count: 10))
            XCTAssertEqual(runs.map(\.advanceSP), Array(repeating: Int64(advance), count: 10))
            XCTAssertTrue(doc.pages.flatMap(\.runs).contains { $0.text == "X" && $0.horizontalPermille == nil })
        }
    }

    func testOuterLineAndInnerMathBoxUseIndependentExpansion() throws {
        // Both lines use cmr10. The outer AV shrinks while the nested one stretches.
        let source = #"""
        \font\body=cmr10\body
        \pdffontexpand\body 20 20 1 autoexpand\relax
        \pdfadjustspacing=2 \parindent=0pt
        \setbox0=\vbox{\hsize=914523sp \parfillskip=0pt \noindent AV\par}
        \hsize=\dimexpr\wd0+905923sp\relax \parfillskip=0pt\noindent AV\hbox{$\copy0$}\par\bye
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                    fontProfile: .computerModern, engineProfile: .pdfTeX)
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text).joined(), "AVAV")
        XCTAssertEqual(runs.compactMap(\.horizontalPermille), [995, 995, 1005, 1005])
        XCTAssertEqual(runs.map(\.advanceSP), [489_063, 489_063, 493_979, 493_979])
        let dvi = try doc.classicDVI()
        for name in ["cmr10-5", "cmr10+5"] {
            XCTAssertNotNil(dvi.range(of: Data(name.utf8)))
        }
    }

    func testDVIPhysicalFontsAndCursor() throws {
        // Original cmr10 A is 491521sp. The autoexpanded fonts in a
        // pdfTeX DVI have zero checksum, even at the same design size.
        for (scale, width, name) in [(1020, 501_351, "cmr10+20"), (980, 481_691, "cmr10-20")] {
            let document = sample(Int64(scale), width: Int64(width))
            let encoded = try JSONEncoder().encode(document)
            let pageIR = try JSONDecoder().decode(PageDocument.self, from: encoded)
            XCTAssertEqual(pageIR.pages[0].runs.map(\.horizontalPermille), [Int64(scale), Int64(scale)])
            let data = try pageIR.classicDVI()
            let header = Data([243, 0, 0, 0, 0, 0, 0, 10, 0, 0, 0, 10, 0, 0, 0, 8] + Array(name.utf8))
            XCTAssertNotNil(data.range(of: header))
            XCTAssertNotNil(data.range(of: Data([235, 0, 65, 65])))
        }
        let legacy = sample(nil, width: 491_521)
        XCTAssertNil(try JSONEncoder().encode(legacy).range(of: Data("horizontalPermille".utf8)))
        for invalid: Int64 in [Int64.min, 499, 2001, Int64.max] {
            XCTAssertThrowsError(try sample(invalid, width: 491_521).classicDVI())
        }
    }

    func testMixedFontDefinitionsAndExpandedLinkWidth() throws {
        let origin = PageCoordinateOrigin.physicalOneInchSP
        let a = GlyphRun(text: "A", xSP: origin, ySP: 12_000_000, sizeSP: 655_360, advanceSP: 501_351,
                         role: "body", link: "#here", source: nil, texFont: "cmr10", texSlot: 65,
                         horizontalPermille: 1020)
        let b = GlyphRun(text: "A", xSP: origin + 501_351, ySP: a.ySP, sizeSP: a.sizeSP,
                         advanceSP: 491_521, role: "body", link: nil, source: nil, texFont: "cmr10", texSlot: 65)
        var page = BarenPage(widthSP: 30_000_000, heightSP: 45_000_000, runs: [a, b])
        page.anchors = [PageAnchor(id: "here", xSP: origin, ySP: a.ySP)]
        let document = PageDocument(version: 1, units: "sp", producer: "baren", pages: [page], inputs: [], messages: [])
        let data = try document.classicDVI()
        XCTAssertNotNil(data.range(of: Data([243, 0, 0, 0, 0, 0, 0, 10, 0, 0, 0, 10, 0, 0, 0, 8] + Array("cmr10+20".utf8))))
        XCTAssertNotNil(data.range(of: Data([243, 1, 75, 241, 96, 121, 0, 10, 0, 0, 0, 10, 0, 0, 0, 5] + Array("cmr10".utf8))))
        // Right edge at (4736287 + 501351)sp expressed in bp.
        XCTAssertNotNil(data.range(of: Data("79.62143 72 sub".utf8)))
    }

    func testReaderAndGraphicsPreserveTheDimensionlessRate() throws {
        for percent in [80, 133, 200] {
            let frame = try ReaderPageFrame(.init(paperWidthMM: 210, paperHeightMM: 297,
                marginsMM: .init(top: 11.25, right: 12.5, bottom: 13.75, left: 14.125), textScalePercent: percent))
            let document = try frame.physicalDocument(sample(1020, width: 501_351, frame: frame))
            let glyph = document.pages[0].runs[0]
            XCTAssertEqual(glyph.horizontalPermille, 1020)
            XCTAssertEqual(glyph.advanceSP, frame.physical(501_351))
            XCTAssertEqual(try PageGraphicsTransform().glyph(glyph).horizontalPermille, 1020)
        }
    }
}
