import XCTest
@testable import BarenCore

final class NewTXMetricsTests: XCTestCase {
    func testExternalFontChecksumsAndCharacterMeasurements() throws {
        // TeX Live at 10pt, measured with pdfTeX fontcharwd, fontcharht
        // and fontchardp. A box alone clamps negative depth to zero.
        let rows: [(String, UInt8, UInt32, Int64, Int64, Int64)] = [
            ("ntx-Regular-tlf-ot1", 65, 1443589763, 473170, 442367, 0),
            ("ntx-Bold-tlf-ot1", 65, 3310208059, 473170, 445972, 0),
            ("ntx-Regular-tlf-t1", 196, 3313552056, 473170, 551485, 0),
            ("ntx-Bold-tlf-t1", 196, 1733765867, 473170, 575733, 0),
            ("ntx-Italic-tlf-t1", 196, 2329192684, 400425, 557056, 0),
            ("ntx-BoldItalic-tlf-t1", 196, 1483346632, 437125, 561315, 0),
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
        XCTAssertEqual(metrics.count, 28)
        for (name, slot, checksum, width, height, depth) in rows {
            let face = try XCTUnwrap(metrics[name])
            XCTAssertEqual(face.designSizeSP, 655360, name)
            XCTAssertEqual(face.checksum, checksum, name)
            XCTAssertEqual(face.width(of: slot, at: 655360), width, name)
            XCTAssertEqual(face.height(of: slot, at: 655360), height, name)
            XCTAssertEqual(face.depth(of: slot, at: 655360), depth, name)
        }
    }

    func testParametersKernAndLigatureMatchTenPointTeX() throws {
        let metrics = try NewTXFonts.metrics.get()
        XCTAssertEqual(metrics["ntxsy"]?.mathParameter(22, at: 655360), 168427)
        XCTAssertEqual(metrics["ntxexx"]?.mathParameter(8, at: 655360), 36700)
        XCTAssertEqual(metrics["ntxexx"]?.mathParameter(13, at: 655360), 65536)
        let face = try XCTUnwrap(metrics["ntx-Regular-tlf-ot1"])
        guard case .kern(let value) = face.pairAction(after: 65, before: 86) else {
            return XCTFail("Missing AV kern")
        }
        XCTAssertEqual(TeXFontMetrics.scaleFixWord(value, sizeSP: 655360), -85197)
        XCTAssertEqual(face.pairAction(after: 102, before: 105), .ligature(operation: 0, replacement: 12))
        XCTAssertEqual(face.width(of: 12, at: 655360), 364380)
    }

    func testRejectsMissingTrailingAndMalformedData() {
        let original = PackageResources.BarenNewTXMetrics_bin
        XCTAssertThrowsError(try NewTXFonts.decode([]))
        XCTAssertThrowsError(try NewTXFonts.decode(Array(original.dropLast())))
        XCTAssertThrowsError(try NewTXFonts.decode(original + [1]))
        var input = original
        guard let i = input.firstIndex(of: 10) else { return XCTFail("Missing metric signature") }
        let nameLength = Int(original[i + 1])
        let size = Int(original[i + 2]) * 256 + Int(original[i + 3])
        let record = original[(i + 1)..<(i + 4 + nameLength + size)]
        XCTAssertThrowsError(try NewTXFonts.decode(original + record))
        for invalidLength in [24, 29] {
            input[i + 2] = 0
            input[i + 3] = UInt8(invalidLength)
            XCTAssertThrowsError(try NewTXFonts.decode(input))
        }
        input = original
        input[i + 4] = 0
        XCTAssertThrowsError(try NewTXFonts.decode(input))
    }
}
