import Foundation
import XCTest
@testable import BarenCore

final class FontPerformanceTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/font-performance")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\def\Large{\fontsize{14.4}{18}\selectfont}\normalsize"#
        return try EngineJob(project: ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                             fontProfile: .computerModern).run("main.tex")
    }

    func testRepeatedSelectionsAndObservableUpdatesMatchOriginal() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let trace = try evaluate(source).messages.filter { $0.hasPrefix("BAREN-") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }

    func testNumericCharactersWithLetterCatcodesAreNotAcceptedByOptimization() throws {
        for name in ["letter-baselineskip", "letter-linespread"] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains("Expected a dimension coefficient"), "\(name): \(error)")
            }
        }
    }
}
