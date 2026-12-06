#if !os(WASI)
import Foundation
import XCTest
@testable import BarenCore

final class PSNFSSTimesPrintCatalogTests: XCTestCase {
    func testLocalCatalogAcceptsAllOrLegacyPSNFSSFacesAndRejectsBadFontData() throws {
        // Outlines are generated externally; use a real bundled OpenType program
        // for validation, without redistributing the optional Nimbus source faces.
        let original = try Baren.resource("BarenPSNFSSTimesDisplay", "json")
        let faces = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: [String: Any]])
        var local = faces.mapValues { ["fonts": $0["fonts"]!, "paths": $0["paths"]!] }
        func decode() throws -> PSNFSSTimesPrintCatalog {
            try PSNFSSTimesPrintCatalog(data: JSONSerialization.data(withJSONObject: [
                "format": "baren-ps2pk35-v1", "notice": "A local font notice", "faces": local
            ]))
        }
        let catalog = try decode()
        let name = "ptmri7t"
        let face = try XCTUnwrap(faces[name])
        let chosen = try catalog.displayFace(name, original: face)
        XCTAssertEqual(chosen["id"] as? String, "BarenLocalNimbusptmri7t")
        XCTAssertEqual(chosen["slots"] as? [[String: Int]], face["slots"] as? [[String: Int]])
        let complete = local
        local = complete.filter { $0.key.hasSuffix("7t") }
        let legacy = try decode()
        XCTAssertNoThrow(try legacy.displayFace(name, original: face))
        XCTAssertThrowsError(try legacy.displayFace("ptmr8t", original: try XCTUnwrap(faces["ptmr8t"])))
        local = complete
        local[name]?["fonts"] = ["unparseable"]
        XCTAssertThrowsError(try decode())
        local.removeValue(forKey: name)
        XCTAssertThrowsError(try decode())
    }
}
#endif
