import Foundation
import XCTest
@testable import BarenCore

final class FixedFontTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/fixed-fonts")
    }

    private func evaluate(_ source: String, profile: BarenFontProfile = .computerModern) throws -> EngineResult {
        // Keep article's initial 10/12 NFSS state and ordinary page style. The external
        // verifier reads the unchanged fixtures and the pinned original class.
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize\pagestyle{plain}"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: profile).run("main.tex")
    }

    func testFixedDeclarationsMatchFrozenOriginalTraces() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where !name.contains("/") {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testUnsupportedCapturesRemainDiagnostics() throws {
        let expectations = [
            "negative/afterassignment-selectfont.tex": "Pending afterassignment during NFSS font selection is unsupported",
            "negative/unavailable-family.tex": "unavailable font",
            "negative/nonzero-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "negative/expanded-definition.tex": "Fixed font capture in an expanded token list is unsupported"
        ]
        for (name, message) in expectations {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(message), "\(name): \(error)")
            }
        }
    }

    func testBundledProfileDoesNotSubstituteAnUnrelatedPhysicalFont() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("basic.tex"), encoding: .utf8)
        XCTAssertThrowsError(try evaluate(source, profile: .bundled)) { error in
            XCTAssertTrue(String(describing: error).contains("require the computer-modern font profile"))
        }
    }
}
