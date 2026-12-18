import Foundation
import XCTest
@testable import BarenCore

final class PGFStandardPrologTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    func testOnlyCompleteFrozenDeclarationsAreRecognized() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Notices/PGF-standard-prologs.json"))
        let frozen = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let rows = frozen["declarations"] as! [[String: Any]]
        XCTAssertEqual(rows.count, 20)
        XCTAssertEqual(rows.map { $0["payload"] as! String }, PGFStandardPrologs.payloads)
        for (index, payload) in PGFStandardPrologs.payloads.enumerated() {
            XCTAssertEqual(PGFStandardPrologs.index(of: payload), index)
            XCTAssertNil(PGFStandardPrologs.index(of: payload + " 0 0 moveto"))
            XCTAssertNil(PGFStandardPrologs.index(of: String(payload.dropLast())))
            XCTAssertNil(PGFStandardPrologs.index(of: payload.replacingOccurrences(of: "def", with: "de f")))
        }
        XCTAssertNil(PGFStandardPrologs.index(of: "! /pgfUnknown{}bind def"))
    }

    func testDVIExportsOnlyTrustedPrologBytesAndKeepsDuplicates() throws {
        let payload = PGFStandardPrologs.payloads[18]
        let texPayload = payload.replacingOccurrences(of: " ", with: #"\space "#)
        let source = "\\documentclass{baren}\\AddToHook{shipout/background}{\\special{" + texPayload +
            "}\\special{" + texPayload + "}}\\begin{document}A\\newpage B\\end{document}"
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(document.dviPGFPrologs, [18, 18, 18, 18])
        let mixed = source.replacingOccurrences(of: "background}{", with: "background}{X")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": mixed],
                                               fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains("mixed driver declarations"))
        }
        let bytes = try document.classicDVI()
        let needle = Data(payload.utf8)
        var offset = bytes.startIndex
        var count = 0
        while let match = bytes.range(of: needle, in: offset..<bytes.endIndex) {
            count += 1
            offset = match.upperBound
        }
        XCTAssertEqual(count, 4)
        var invalid = document
        invalid.dviPGFPrologs = [-1]
        XCTAssertThrowsError(try invalid.classicDVI())
        invalid.dviPGFPrologs = [PGFStandardPrologs.payloads.count]
        XCTAssertThrowsError(try invalid.classicDVI())
    }
}
