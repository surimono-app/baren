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
        let page = BarenPage(widthSP: 30_000_000, heightSP: 45_000_000, runs: [a, b])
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
