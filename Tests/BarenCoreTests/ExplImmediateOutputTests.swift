import Foundation
import XCTest
@testable import BarenCore

final class ExplImmediateOutputTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-immediate-output")
    }

    private func cases() throws -> [String: [String: Any]] {
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        return expected["cases"] as! [String: [String: Any]]
    }

    private func observed(_ messages: [String]) -> [String] {
        messages.flatMap { $0.components(separatedBy: .newlines) }.filter { $0.hasPrefix("BAREN-") }
    }

    func testImmediateOutputMatchesOriginalExpansionStateAndDestinations() throws {
        for (name, expected) in try cases().sorted(by: { $0.key < $1.key }) where expected["exit"] as! Int == 0 {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(observed(result.document.messages), expected["terminal"] as! [String], name)
                XCTAssertEqual(observed(result.auxiliary.logOnly ?? []), expected["logOnly"] as! [String], name)
                XCTAssertEqual(result.auxiliary.files["iow.txt"], expected["file"] as? String, name)
            }
        }
    }

    func testUndefinedExpansionAndInvalidPrefixRemainErrors() throws {
        let reasons = ["undefined-e.tex": "Undefined control sequence", "global-prefix-equal.tex": "Invalid assignment after global prefix"]
        for (name, reason) in reasons {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true, name + ": " + String(describing: error))
            }
        }
    }
}
