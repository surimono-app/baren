import Foundation
import XCTest
import BarenCore

final class PageDocumentExportTests: XCTestCase {
    private func sample() throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}AV\end{document}"#
        ], fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testCurrentDocumentRoundTripsThroughThePublicExporters() throws {
        let source = try sample()
        let json = try Baren.json(source)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: json)
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.units, "sp")
        XCTAssertEqual(try Baren.json(decoded), json)
        XCTAssertEqual(try decoded.classicDVI(), try source.classicDVI())
        XCTAssertTrue(try Baren.html(decoded).contains(#"id="baren-document""#))
    }

    func testUnsupportedPageHeadersAreNotReexportedAsKnownGeometry() throws {
        let bytes = try Baren.json(sample())
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for (version, units) in [(2, "sp"), (0, "sp"), (1, "bp"), (1, "SP")] {
            fields["version"] = version
            fields["units"] = units
            let data = try JSONSerialization.data(withJSONObject: fields)
            let decoded = try JSONDecoder().decode(PageDocument.self, from: data)
            func check(_ error: Error) {
                XCTAssertEqual((error as? BarenError)?.description,
                               "Unsupported Baren page document: expected version 1 and units sp")
            }
            XCTAssertThrowsError(try Baren.json(decoded), "\(version)/\(units)", check)
            XCTAssertThrowsError(try Baren.html(decoded), "\(version)/\(units)", check)
            XCTAssertThrowsError(try decoded.classicDVI(), "\(version)/\(units)", check)
        }
    }
}
