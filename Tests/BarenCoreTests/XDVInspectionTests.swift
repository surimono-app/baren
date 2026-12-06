import Foundation
import XCTest
import BarenCore

final class XDVInspectionTests: XCTestCase {
    private func sample(_ name: String) throws -> Data {
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try Data(contentsOf: base.appendingPathComponent("Fixtures/xdv-native/" + name + ".xdv"))
    }

    func testXeTeXNativeRunsRetainLogicalTextAndTheirActualGlyphs() throws {
        let doc = try XDVInspection.inspect(sample("opentype"))
        XCTAssertEqual(doc.pages.count, 1)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.actualText), ["office","office"])
        XCTAssertEqual(runs.map(\.widthSP), [1455555,1492910])
        XCTAssertEqual(runs.map { $0.glyphs.map(\.id) }, [[81,123,43,50],[81,55,55,66,43,50]])
        XCTAssertEqual(runs.map(\.xSP), [4063232,4063232])
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, 12 * 65536)
        XCTAssertEqual(String(decoding: doc.pages[0].specials[0].payload, as: UTF8.self), "pdf:pagesize default")
    }

    func testMultipageRunsWithNoLogicalTextAndWithSupplementaryUnicode() throws {
        let doc = try XDVInspection.inspect(sample("native-glyphs"))
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertNil(doc.pages[0].runs[0].actualText)
        let run = doc.pages[1].runs[0]
        XCTAssertEqual(run.actualText, "A😀B")
        XCTAssertEqual(run.glyphs.count, 3)
        let face = try XCTUnwrap(doc.fonts.first { $0.id == run.fontID })
        XCTAssertEqual(face.rgba, 0x224466ff)
        XCTAssertEqual(face.extend, 72090)
        XCTAssertEqual(face.slant, 9830)
    }

    func testTruncatedOperandsMissingTrailerAndNonXDVAreRejected() throws {
        let data = try sample("opentype")
        for length in [0,1,20,140,188,220,data.count-8] {
            XCTAssertThrowsError(try XDVInspection.inspect(data.prefix(length)))
        }
        var other = data
        other[1] = 2
        XCTAssertThrowsError(try XDVInspection.inspect(other))
    }

    func testInvalidUTF16AndUnrecordedNativeFontAreRejected() throws {
        var data = try sample("native-glyphs")
        let needle = Data([0,65,0xd8,0x3d,0xde,0,0,66])
        let offset = try XCTUnwrap(data.range(of: needle)?.lowerBound)
        data[offset+2] = 0xdc
        XCTAssertThrowsError(try XDVInspection.inspect(data))

        var noFont = try sample("opentype")
        let selection = try XCTUnwrap(noFont.range(of: Data([212,254,0,6,0,111]))?.lowerBound)
        noFont[selection] = 171 // select native font zero, which the fixture never defines
        XCTAssertThrowsError(try XDVInspection.inspect(noFont))
    }
}
