import XCTest
@testable import BarenCore

final class PDFVectorGlyphTests: XCTestCase {
    func testPrintableLatinSlotsAndCubicOutlines() throws {
        for font in [PDFVectorPage.Font.helvetica, .helveticaBold, .helveticaOblique, .helveticaBoldOblique, .times] {
            for code in UInt8(32)...126 {
                let glyph = try PDFVectorGlyph.find(code, in: font)
                XCTAssertGreaterThan(glyph.advance, 0)
                if code == 32 { XCTAssertTrue(glyph.segments.isEmpty); continue }
                XCTAssertEqual(glyph.segments.first?.kind, .move)
                XCTAssertEqual(glyph.segments.last?.kind, .close)
                XCTAssertTrue(glyph.segments.allSatisfy { $0.points.allSatisfy(\.isFinite) })
            }
            XCTAssertThrowsError(try PDFVectorGlyph.find(127, in: font))
        }
        XCTAssertEqual(try PDFVectorGlyph.find(39, in: .helvetica).advance, 191)
        XCTAssertEqual(try PDFVectorGlyph.find(39, in: .times).advance, 180)
        XCTAssertEqual(try PDFVectorGlyph.find(96, in: .helvetica).advance, 222)
        XCTAssertEqual(try PDFVectorGlyph.find(96, in: .times).advance, 333)
        XCTAssertEqual(try PDFVectorGlyph.find(45, in: .helvetica).advance, 584)
        XCTAssertEqual(try PDFVectorGlyph.find(45, in: .times).advance, 564)
        XCTAssertEqual(try PDFVectorGlyph.find(65, in: .helvetica).advance, 667)
        XCTAssertTrue(try PDFVectorGlyph.find(48, in: .helvetica).segments.contains { $0.kind == .curve })
    }

    func testWeightAndSlantSelectDistinctLatinOutlines() throws {
        let faces: [PDFVectorPage.Font] = [.helvetica, .helveticaBold, .helveticaOblique, .helveticaBoldOblique]
        let glyphs = try faces.map { try PDFVectorGlyph.find(65, in: $0) }
        XCTAssertEqual(glyphs.map(\.advance), [667, 722, 667, 722])
        XCTAssertEqual(Set(glyphs.map { $0.segments.flatMap(\.points) }).count, faces.count)
    }

    func testDingbatsMarkersUseStandardSlotsAndRejectUnmappedCharacters() throws {
        let metrics: [UInt8: [Int]] = [
            108: [791, 35, -14, 757, 705], 110: [761, 35, 0, 726, 692],
            115: [892, 35, 0, 858, 705], 116: [892, 35, -14, 858, 692],
            117: [788, 35, -14, 754, 705]
        ]
        let blank = try PDFVectorGlyph.find(32, in: .dingbats)
        XCTAssertEqual(blank.advance, 278)
        XCTAssertTrue(blank.segments.isEmpty)
        for code in UInt8.min...UInt8.max where code != 32 {
            guard let bounds = metrics[code] else {
                XCTAssertThrowsError(try PDFVectorGlyph.find(code, in: .dingbats))
                continue
            }
            let glyph = try PDFVectorGlyph.find(code, in: .dingbats)
            XCTAssertEqual(glyph.segments.first?.kind, .move)
            XCTAssertEqual(glyph.segments.last?.kind, .close)
            let points = glyph.segments.flatMap(\.points)
            let xs = stride(from: 0, to: points.count, by: 2).map { points[$0] }
            let ys = stride(from: 1, to: points.count, by: 2).map { points[$0] }
            XCTAssertEqual([Double(glyph.advance), try XCTUnwrap(xs.min()), try XCTUnwrap(ys.min()),
                            try XCTUnwrap(xs.max()), try XCTUnwrap(ys.max())], bounds.map(Double.init))
        }
    }

    func testSymbolKeepsItsOwnSlotsAndAdvances() throws {
        let lambda = try PDFVectorGlyph.find(76, in: .symbol)
        let theta = try PDFVectorGlyph.find(113, in: .symbol)
        XCTAssertEqual(lambda.advance, 686)
        XCTAssertEqual(theta.advance, 521)
        XCTAssertNotEqual(lambda.segments.count, try PDFVectorGlyph.find(76, in: .times).segments.count)
        XCTAssertTrue(theta.segments.contains { $0.kind == .curve })
        XCTAssertThrowsError(try PDFVectorGlyph.find(34, in: .symbol))
        let missing = (32...126).filter { (try? PDFVectorGlyph.find(UInt8($0), in: .symbol)) == nil }
        XCTAssertEqual(missing, [34, 36, 39, 64, 92, 94, 96, 126])
    }
}
