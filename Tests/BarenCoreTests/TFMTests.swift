import Foundation
import XCTest
@testable import BarenCore

final class TFMTests: XCTestCase {
    /// An original minimal TFM. The A dimensions and glue values are
    /// numerical probes of cmr10; no external font file is needed.
    private func fixture() -> Data {
        let counts: [UInt16] = [22, 2, 65, 66, 2, 2, 1, 1, 0, 0, 0, 6]
        let words: [UInt32] = [
            0, 10 << 20,
            0x0110_0000, 0,
            0, 0x000c_0002, 0, 0x000a_eeee, 0, 0,
            0, 0x0005_5556, 0x0002_aaab, 0x0001_c71d, 0, 0
        ]
        var bytes: [UInt8] = []
        for value in counts {
            bytes += [UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
        }
        for value in words {
            bytes += [UInt8(value >> 24), UInt8(truncatingIfNeeded: value >> 16),
                      UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]
        }
        return Data(bytes)
    }

    func testWidthsAndGlueMatchPdfTeXSp() throws {
        let metrics = try TeXFontMetrics(data: fixture())
        XCTAssertEqual(metrics.designSizeSP, 655360)
        XCTAssertEqual(metrics.width(of: 65, at: 655360), 491521)
        XCTAssertEqual(metrics.height(of: 65, at: 655360), 447828)
        XCTAssertEqual(metrics.depth(of: 65, at: 655360), 0)
        XCTAssertEqual(metrics.width(of: 65, at: 1122304), 841730)
        XCTAssertEqual(metrics.width(of: 65, at: 13115261), 9836470)
        let glue = try XCTUnwrap(metrics.interwordGlue(at: 655360))
        XCTAssertEqual(glue.space, 218453)
        XCTAssertEqual(glue.stretch, 109226)
        XCTAssertEqual(glue.shrink, 72818)
        XCTAssertNil(metrics.width(of: 66, at: 655360))
        XCTAssertNil(metrics.width(of: 64, at: 655360))
        XCTAssertNil(metrics.width(of: 65, at: 1 << 27))
        XCTAssertNil(metrics.width(of: 65, at: -1))
    }

    func testZeroPaddedTfmBlocks() throws {
        var padded = fixture()
        padded.append(Data(repeating: 0, count: 512 - padded.count))
        XCTAssertEqual(try TeXFontMetrics(data: padded).width(of: 65, at: 655360), 491521)
        padded[padded.count - 1] = 1
        XCTAssertThrowsError(try TeXFontMetrics(data: padded))
    }

    func testRejectsInvalidLengthsIndexesAndSignBytes() {
        var broken = fixture()
        broken[33] = 0xf0
        XCTAssertThrowsError(try TeXFontMetrics(data: broken)) {
            XCTAssertEqual($0 as? TeXFontMetrics.ParseError, .invalidCharacterIndex)
        }
        broken = fixture()
        broken[44] = 0x7f
        XCTAssertThrowsError(try TeXFontMetrics(data: broken))
        broken = fixture()
        broken.removeLast()
        XCTAssertThrowsError(try TeXFontMetrics(data: broken))
    }

    func testSignedDimensionAndDistinctZeroWidthCharacter() throws {
        var signed = fixture()
        signed.replaceSubrange(44..<48, with: [0xff, 0xf8, 0, 0])
        XCTAssertEqual(try TeXFontMetrics(data: signed).width(of: 65, at: 655360), -327680)
        signed.replaceSubrange(44..<48, with: [0, 0, 0, 0])
        let metrics = try TeXFontMetrics(data: signed)
        XCTAssertEqual(metrics.width(of: 65, at: 655360), 0)
        XCTAssertNil(metrics.width(of: 66, at: 655360))
    }
}
