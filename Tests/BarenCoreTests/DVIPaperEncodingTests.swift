import Foundation
import XCTest
@testable import BarenCore

final class DVIPaperEncodingTests: XCTestCase {
    private func fixture() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/dvips-paper/expected.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    private func references() throws -> [[String: Any]] {
        try fixture()["cases"] as! [[String: Any]]
    }

    func testEveryScaledPointFractionMatchesOriginalTeXDecimalTrace() throws {
        // The expected digest was recorded from the pinned pdfTeX executable,
        // using all-fractions.tex. It is independent of the Swift formatter.
        // FNV makes the complete original trace testable without a 65k-line
        // fixture or an additional crypto dependency; SHA256 is also recorded.
        let oracle = try fixture()["decimalFractionOracle"] as! [String: Any]
        XCTAssertEqual(oracle["cases"] as? Int, 65_536)
        var hash: UInt64 = 14_695_981_039_346_656_037
        for fraction in Int64(0)..<65_536 {
            for byte in "\(fraction):\(TeXDimensionFormat.decimal(fraction))pt\n".utf8 {
                hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211
            }
        }
        XCTAssertEqual(String(hash), oracle["recordsFNV1a64"] as? String)
    }

    func testEmittedFivePlacePtPreservesEveryScaledPointFraction() throws {
        // This is a round-trip contract, not the driver's lossy parser. Check
        // every fractional sp, including the two sides of a decimal carry.
        for fraction in Int64(0)..<65_536 {
            let sp = 655_360 + fraction
            let encoded = try DVIPaperEncoding.Dimension(sp)
            let decimal = try XCTUnwrap(Double(encoded.payload.dropLast(2)))
            XCTAssertEqual(Int64((decimal * 65_536).rounded()), sp)
        }
        XCTAssertEqual(try DVIPaperEncoding.Dimension(1).payload, "0.00002pt")
        XCTAssertEqual(try DVIPaperEncoding.Dimension(65_535).payload, "0.99998pt")
        XCTAssertEqual(try DVIPaperEncoding.Dimension(65_536).payload, "1.00000pt")
    }

    func testTeXDecimalStoppingAtB6HeightAndAdjacentScaledPoints() throws {
        // Original TeX \the results, not nearest-five-decimal expectations.
        let cases: [(Int64, String, Int64)] = [
            (32_818_363, "500.76848", 32_818_361),
            (32_818_364, "500.7685", 32_818_364),
            (32_818_365, "500.76851", 32_818_364)
        ]
        for (sp, decimal, driverSP) in cases {
            XCTAssertEqual(TeXDimensionFormat.decimal(sp), decimal)
            XCTAssertEqual(TeXDimensionFormat.decimal(-sp), "-" + decimal)
            XCTAssertEqual(try DVIPaperEncoding.Dimension(sp).dvipsSP, driverSP)
        }
        XCTAssertEqual(try DVIPaperEncoding.Dimension(32_818_364).payload, "500.76850pt")
        XCTAssertEqual(TeXDimensionFormat.decimal(0), "0.0")
    }

    func testEightOriginalSheetsMatchDriverDimensionsMatrixAnd24Positions() throws {
        let rows = try references()
        XCTAssertEqual(rows.count, 8)
        for row in rows {
            let name = row["case"] as! String
            let physical = row["texPaperSP"] as! [Int64]
            let expectedStart = row["dvipsStartArguments"] as! [Int64]
            let paper = try DVIPaperEncoding(widthSP: physical[0], heightSP: physical[1])
            XCTAssertEqual(paper.width.dvipsSP, expectedStart[0], name)
            XCTAssertEqual(paper.height.dvipsSP, expectedStart[1], name)
            let geometry = try Dvips600PageGeometry(paper: paper)
            let driver = row["driver"] as! [String: NSNumber]
            XCTAssertEqual(geometry.paperWidthBP, driver["paperWidthBP"]!.floatValue, name)
            XCTAssertEqual(geometry.paperHeightBP, driver["paperHeightBP"]!.floatValue, name)
            let matrix = (row["currentMatrix"] as! [NSNumber]).map(\.floatValue)
            XCTAssertEqual([geometry.scale.x, 0, 0, geometry.scale.y,
                            geometry.translation.x, geometry.translation.y], matrix, name)
            let points = row["hsCurrentpoint"] as! [[NSNumber]]
            // The original DVI movements reach these integral dvips positions.
            // They are separately retained from GS currentpoint (which need
            // not be integral). No production DVI movement emulator is claimed.
            for (index, point) in [(538, 523), (642, 523), (640, 496)].enumerated() {
                let actual = try geometry.currentPoint(deviceX: Int32(point.0), deviceY: Int32(point.1))
                XCTAssertEqual(actual.x, points[index][0].floatValue, "\(name) p\(index) x")
                XCTAssertEqual(actual.y, points[index][1].floatValue, "\(name) p\(index) y")
            }
        }
    }

    func testA4AndItsFractionalHeightRetainDifferentDriverPaper() throws {
        let a4 = try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: 39_158_276, heightSP: 55_380_990))
        let taller = try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: 39_158_276, heightSP: 55_382_854))
        XCTAssertEqual(a4.translation, taller.translation)
        XCTAssertEqual(a4.paper.height.dvipsSP, 55_380_987)
        XCTAssertEqual(taller.paper.height.dvipsSP, 55_382_852)
        XCTAssertEqual(taller.paperHeightBP - a4.paperHeightBP, 0.0283203125)
        // Both reference PDFs have a 595x842 MediaBox. That box and the final
        // matrix cannot recover the distinct paper heights needed by H.V.
        let rows = try references()
        XCTAssertEqual(rows[0]["pdfMediaBox"] as? [Int], rows[7]["pdfMediaBox"] as? [Int])
    }

    func testClassicWriterUsesPhysicalReaderPaperAndKeepsFivePlaceFormat() throws {
        let reader = ReaderPageLayout(paperWidthMM: 210, paperHeightMM: 297.01,
                                      marginsMM: .init(top: 12.3, right: 13.4, bottom: 14.5, left: 15.6),
                                      textScalePercent: 137)
        let source = #"\documentclass{baren}\begin{document}A\end{document}"#
        let document = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            fontProfile: .computerModern, engineProfile: .dvi, readerLayout: reader).document
        let page = try XCTUnwrap(document.pages.first)
        let width = page.mediaWidthSP ?? page.widthSP, height = page.mediaHeightSP ?? page.heightSP
        XCTAssertEqual(width, 39_158_276)
        // Reader mm uses the exact physical conversion rounded to sp; TeX's
        // own mm scanner in the original fixture is a separate input path.
        XCTAssertEqual(height, 55_382_855)
        let paper = try DVIPaperEncoding(widthSP: width, heightSP: height)
        let dvi = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains(paper.payload))
        XCTAssertEqual(dvi.components(separatedBy: "papersize=").count - 1, document.pages.count)
        XCTAssertEqual(paper.width.physicalSP, width)
        XCTAssertEqual(paper.height.physicalSP, height)
    }

    func testDimensionAndNumericalModelBoundsAreExplicit() throws {
        for value in [Int64.min, -1, 0, Int64(Int32.max) + 1, Int64.max] {
            XCTAssertThrowsError(try DVIPaperEncoding.Dimension(value))
        }
        XCTAssertNoThrow(try DVIPaperEncoding.Dimension(Int64(Int32.max)))
        XCTAssertThrowsError(try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: 1, heightSP: 65_536)))
        XCTAssertThrowsError(try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: Int64(Int32.max), heightSP: 1)))
        let geometry = try Dvips600PageGeometry(paper: DVIPaperEncoding(widthSP: 39_158_276, heightSP: 55_380_990))
        XCTAssertNoThrow(try geometry.currentPoint(deviceX: -16_777_216, deviceY: 16_777_216))
        XCTAssertThrowsError(try geometry.currentPoint(deviceX: -16_777_217, deviceY: 0))
        XCTAssertThrowsError(try geometry.currentPoint(deviceX: 0, deviceY: 16_777_217))
    }

    func testHSSpecialWithoutAShippedPrologIsRejected() throws {
        let source = #"\documentclass{baren}\begin{document}A\special{ps:SDict begin H.S end}B\end{document}"#
        for profile in [BarenEngineProfile.dvi, .standard] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                fontProfile: .computerModern, engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("H.S"), "\(error)")
                if profile == .dvi {
                    XCTAssertTrue(String(describing: error).contains("requires a shipped hdvips prolog"), "\(error)")
                }
            }
        }
    }
}
