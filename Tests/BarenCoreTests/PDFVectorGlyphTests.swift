import XCTest
@testable import BarenCore

final class PDFVectorGlyphTests: XCTestCase {
    func testPrintableLatinSlotsAndCubicOutlines() throws {
        for font in [PDFVectorPage.Font.helvetica, .times] {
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
