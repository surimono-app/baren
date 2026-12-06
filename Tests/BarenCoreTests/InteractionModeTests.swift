import Foundation
import XCTest
@testable import BarenCore

final class InteractionModeTests: XCTestCase {
    func testModesAssignmentsAliasesAndGroupsMatchOriginalTeX() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/interaction-mode")
        let source = try String(contentsOf: root.appendingPathComponent("modes.tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["BAREN-INITIAL=3", "BAREN-BATCH=0", "BAREN-AFTER-GROUP=0",
            "BAREN-NONSTOP=1", "BAREN-SCROLL=2", "BAREN-ALIAS=1", "BAREN-AFTER-ASSIGNMENT=2",
            "BAREN-AFTER=0", "BAREN-AFTER=3", "BAREN-VBOX=1", "BAREN-AFTER-BOX=1", "BAREN-AFTER-MATH=2"])
        let fresh = try TeXEngine.evaluate(entry: "fresh.tex", files: ["fresh.tex": #"\typeout{MODE=\the\interactionmode}"#])
        XCTAssertEqual(fresh.messages, ["MODE=3"])
    }

    func testInvalidModesAndRegisterArithmeticRemainErrors() {
        for value in [-1, 4] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": "\\interactionmode=" + String(value) + " "])) {
                XCTAssertTrue(String(describing: $0).contains("Interaction mode outside 0...3"), String(describing: $0))
            }
        }
        for operation in ["advance", "multiply", "divide"] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": "\\" + operation + #"\interactionmode by1"#])) {
                XCTAssertTrue(String(describing: $0).contains("Expected a count or dimension register after " + operation), String(describing: $0))
            }
        }
    }

    func testEveryModeKeepsCompilationDiagnosticsEnabled() {
        for mode in ["batchmode", "nonstopmode", "scrollmode", "errorstopmode"] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": "\\" + mode + #"\undefinedAfterMode"#])) {
                XCTAssertTrue(String(describing: $0).contains("undefinedAfterMode"), String(describing: $0))
            }
        }
    }
}
