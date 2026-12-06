import Foundation
import XCTest
@testable import BarenCore

final class ExplNoValuePredicateTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-no-value-predicate")
        let expected = try XCTUnwrap(JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))).cases[name])
        XCTAssertEqual(expected.exit, 0)
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-NOVALUE:") },
                           expected.trace, name)
        }
    }

    func testMissingEmptyAndPresentOptionalArguments() throws { try compare("optional-arguments.tex") }
    func testLiteralTokensAreNotExpanded() throws { try compare("literal-and-expansion.tex") }
    func testPublicConditionalRedefinitionsDoNotChangePredicate() throws { try compare("saved-public-helpers.tex") }
    func testAssignmentHookOrder() throws { try compare("assignment-hook.tex") }
    func testSurroundingTokensPreventMarkerRecognition() throws { try compare("surrounding-tokens.tex") }
}
