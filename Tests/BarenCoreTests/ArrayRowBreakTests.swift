import Foundation
import XCTest
@testable import BarenCore

final class ArrayRowBreakTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/array-row-break")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\begin{document}"#, with: #"\begin{document}\baselineskip12pt\lineskip1pt\lineskiplimit0pt"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": #"\arraycolsep5pt\tabcolsep6pt\arrayrulewidth.4pt\doublerulesep2pt"#], fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-ROW:") },
                           expected.trace, name)
        }
    }

    func testCurrentHelpers() throws { try compare("current-helpers") }
    func testNegativeGap() throws { try compare("negative-gap") }
    func testPlain() throws { try compare("plain") }
    func testPositiveDepth() throws { try compare("positive-depth") }
    func testSavedMeaning() throws { try compare("saved-meaning") }
    func testStar() throws { try compare("star") }
    func testZeroGap() throws { try compare("zero-gap") }
    func testTabularStar() throws { try compare("tabular-star") }
    func testTabularPositiveDepth() throws { try compare("tabular-positive-depth") }
    func testTabularNegativeGap() throws { try compare("tabular-negative-gap") }
    func testTabularCurrentHelpers() throws { try compare("tabular-current-helpers") }
    func testTabularZeroGap() throws { try compare("tabular-zero-gap") }
    func testTabularPlain() throws { try compare("tabular-plain") }
    func testTabularSavedMeaning() throws { try compare("tabular-saved-meaning") }

    func testInvalidOptionalDimensionRemainsAnError() throws {
        for name in ["invalid-dimension", "tabular-invalid-dimension"] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("negative/" + name), "probe.cls": ""])) {
                XCTAssertTrue(String(describing: $0).contains("Expected a dimension coefficient"), String(describing: $0))
            }
        }
    }
}
