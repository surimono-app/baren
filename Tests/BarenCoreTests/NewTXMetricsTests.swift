import XCTest
@testable import BarenCore

final class NewTXMetricsTests: XCTestCase {
    func testExternalFontChecksumsAndCharacterMeasurements() throws {
        // TeX Live at 10pt, measured with pdfTeX fontcharwd, fontcharht
        // and fontchardp. A box alone clamps negative depth to zero.
        let rows: [(String, UInt8, UInt32, Int64, Int64, Int64)] = [
            ("ntx-Regular-tlf-ot1", 65, 1443589763, 473170, 442367, 0),
            ("ntx-Bold-tlf-ot1", 65, 3310208059, 473170, 445972, 0),
            ("ntxmi1", 120, 598626385, 310640, 283770, 6553),
            ("ntxmi15", 120, 3487914529, 420741, 284426, 5242),
            ("ntxsy7", 121, 3197001613, 327680, 442367, 93060),
            ("ntxmia", 61, 15418685, 416808, 256901, -87164),
            ("ntxsy", 207, 3107127954, 416808, 325713, 0),
            ("ts1-qtmr", 136, 3506013807, 229376, 301138, 0),
            ("rm-qhvr", 90, 3034324214, 400425, 479723, 0),
            ("ntxexx", 0, 1780018273, 244449, 36700, 698941)
        ]
        let metrics = try NewTXFonts.metrics.get()
        XCTAssertEqual(Set(metrics.keys), NewTXFonts.names)
        XCTAssertEqual(metrics.count, 24)
        for (name, slot, checksum, width, height, depth) in rows {
            let face = try XCTUnwrap(metrics[name])
            XCTAssertEqual(face.designSizeSP, 655360, name)
            XCTAssertEqual(face.checksum, checksum, name)
            XCTAssertEqual(face.width(of: slot, at: 655360), width, name)
            XCTAssertEqual(face.height(of: slot, at: 655360), height, name)
            XCTAssertEqual(face.depth(of: slot, at: 655360), depth, name)
        }
    }

    func testRejectsMissingTrailingAndMalformedData() {
        let original = PackageResources.BarenNewTXMetrics_bin
        XCTAssertThrowsError(try NewTXFonts.decode([]))
        XCTAssertThrowsError(try NewTXFonts.decode(Array(original.dropLast())))
        XCTAssertThrowsError(try NewTXFonts.decode(original + [1]))
        var input = original
        guard let i = input.firstIndex(of: 10) else { return XCTFail("Missing metric signature") }
        input[i + 4] = 0
        XCTAssertThrowsError(try NewTXFonts.decode(input))
    }
}
