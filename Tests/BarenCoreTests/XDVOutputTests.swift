import Foundation
import XCTest
import BarenCore

final class XDVOutputTests: XCTestCase {
    private func example(_ name: String) throws -> XDVInspection {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let file = tests.appendingPathComponent("Fixtures/xdv-native/" + name + ".xdv")
        return try XDVInspection.inspect(Data(contentsOf: file))
    }

    private func object(_ doc: XDVInspection) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any])
    }

    private func changingPage(_ name: String = "opentype", edit: (inout [String: Any]) -> Void) throws -> XDVInspection {
        var data = try object(example(name))
        var pages = try XCTUnwrap(data["pages"] as? [[String: Any]])
        edit(&pages[0])
        data["pages"] = pages
        return try JSONDecoder().decode(XDVInspection.self, from: JSONSerialization.data(withJSONObject: data))
    }

    func testWritingRealXeTeXNativeGlyphsRetainsCoordinatesAndNativeFontOptions() throws {
        for name in ["opentype", "native-glyphs"] {
            let original = try example(name)
            let binary = try original.encodedXDV()
            let new = try XDVInspection.inspect(binary)
            XCTAssertEqual(try object(new) as NSDictionary, try object(original) as NSDictionary)
            XCTAssertEqual(binary.count % 4, 0)
        }
    }

    func testColorAndOverlappingRuleStayInTheSpecifiedPaintOrder() throws {
        let input = try changingPage {
            $0["specials"] = [["xSP": 1, "ySP": 2, "payload": Data("color push rgb 1 0 0".utf8).base64EncodedString()],
                              ["xSP": 1, "ySP": 2, "payload": Data("color pop".utf8).base64EncodedString()]]
            $0["rules"] = [["xSP": 1, "baselineSP": 2, "heightSP": 3, "widthSP": 4]]
            $0["order"] = ["run", "special", "rule", "special", "run"]
        }
        XCTAssertEqual(try object(XDVInspection.inspect(input.encodedXDV())) as NSDictionary, try object(input) as NSDictionary)
    }

    func testAmbiguousOrderUnsupportedSpecialAndInvalidCoordinatesProduceDiagnostics() throws {
        let missingOrder = try changingPage { $0.removeValue(forKey: "order") }
        XCTAssertThrowsError(try missingOrder.encodedXDV())
        let omittedRule = try changingPage { $0["order"] = ["special", "run"] }
        XCTAssertThrowsError(try omittedRule.encodedXDV())
        let unknown = try changingPage {
            $0["specials"] = [["xSP": 0, "ySP": 0, "payload": Data("pdf:bann".utf8).base64EncodedString()]]
        }
        XCTAssertThrowsError(try unknown.encodedXDV())
        let outOfRange = try changingPage {
            $0["rules"] = [["xSP": Int64.max, "baselineSP": 0, "heightSP": 3, "widthSP": 4]]
            $0["order"] = ["special", "run", "rule", "run"]
        }
        XCTAssertThrowsError(try outOfRange.encodedXDV())
    }
}
