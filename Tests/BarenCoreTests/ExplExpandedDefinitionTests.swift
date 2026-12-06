import Foundation
import XCTest
@testable import BarenCore

final class ExplExpandedDefinitionTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-expanded-definitions")

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-EXPDEF:") },
                       expected.cases[name + ".tex"]?.trace)
    }

    func testAllTwentyFourEntryPointsCaptureExpandedBodies() throws { try compare("all-variants") }
    func testExplicitDelimitersAndDefinitionTimeExpansion() throws { try compare("literal-and-delimited") }
    func testLocalGlobalAndNewDefinitionScopes() throws { try compare("scope") }
    func testProtectedDefinitionsSurviveExpandedCalls() throws { try compare("protected") }
    func testComputedControlNamesAndProtectedScopes() throws { try compare("named") }
    func testUnexpandedMaterialAndParagraphArguments() throws { try compare("unexpanded-and-long") }
    func testAssignmentHookAndCurrentBaseDefinition() throws { try compare("assignment-and-redefinition") }
    func testSavedPrimitivesSurvivePublicPrimitiveRedefinitions() throws { try compare("primitive-redefinition") }
    func testCurrentFreeCheckAndAssignmentPrefixes() throws { try compare("live-check-and-prefix") }

    func testDefinitionErrorsRemainErrors() throws {
        for (name, reason) in [
            ("already-defined", "Control sequence already defined"),
            ("bad-parameter", "Macro parameters must be numbered in order"),
            ("undefined-expansion", "Undefined control sequence")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: "{article}", with: "{baren}")
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }
}
