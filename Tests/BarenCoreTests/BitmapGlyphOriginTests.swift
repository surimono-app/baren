import Foundation
import XCTest
@testable import BarenCore

final class BitmapGlyphOriginTests: XCTestCase {
    func testExistingHTMLFunctionReferencesRemainSourceCompatible() throws {
        let plain: (PageDocument) throws -> String = Baren.html(_:)
        let withTimes: (PageDocument, PSNFSSTimesPrintCatalog?) throws -> String = Baren.html(_:psnfssTimes:)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}AB\end{document}"#])
        XCTAssertEqual(try plain(document), try withTimes(document, nil))
    }

    func testBitmapOriginOnlyAffectsHTMLExportAndPreservesLogicalDocument() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\begin{document}AB\end{document}"#])
        let before = try Baren.json(document)
        let normal = try Baren.html(document)
        let explicitDefault = try Baren.html(document, bitmapOrigin: .metafont)
        let pk = try Baren.html(document, bitmapOrigin: .dvipdfmx)
        XCTAssertEqual(normal, explicitDefault)
        XCTAssertTrue(normal.contains(#"<script type="application/json" id="baren-document">"#))
        XCTAssertTrue(pk.contains(#"<script type="application/json" id="baren-document" data-bitmap-origin="dvipdfmx">"#))
        let start = try XCTUnwrap(pk.range(of: #"data-bitmap-origin="dvipdfmx">"#))
        let end = try XCTUnwrap(pk.range(of: "</script>", range: start.upperBound..<pk.endIndex))
        let restored = try JSONDecoder().decode(PageDocument.self,
            from: Data(pk[start.upperBound..<end.lowerBound].utf8))
        XCTAssertEqual(try Baren.json(restored), before)
        XCTAssertEqual(try Baren.json(document), before)
    }
}
