import Foundation
import XCTest
@testable import BarenCore

final class ExplXVariantTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-x-variants")

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-XVAR:") || $0.hasPrefix("NEXT036:") },
                       expected.cases[name + ".tex"]?.trace)
    }

    func testConditionalFormsExpandArgumentsWithoutTouchingBranches() throws { try compare("conditional-forms") }
    func testMixedArgumentConversionsPreserveUnexpandedArguments() throws { try compare("mixed-arguments") }
    func testXVariantsRemainProtectedInsideExpandedDefinitions() throws { try compare("protection") }
    func testCurrentBaseForwardDeclarationAndGlobalVariantScope() throws { try compare("redefinition-and-scope") }
    func testExpansionDefinitionFiresAssignmentHookAndRestoresAtGroupEnd() throws { try compare("assignment-hook") }
    func testLiteralParameterMarkersParagraphsAndNestedGroups() throws { try compare("parameter-and-long") }
    func testComputedNamesAndEightConvertedArguments() throws { try compare("named-and-many") }
    func testPredefinedAdaptersUseSavedDefinitionPrimitive() throws { try compare("predefined-and-primitives") }
    func testPinnedConditionalTStop() throws { try compare("pinned-conditional-T") }
    func testPinnedConditionalTFStop() throws { try compare("pinned-conditional-TF") }
    func testMixedEExpansionPreservesLiteralParameterBeforeDigit() throws { try compare("mixed-e-parameter") }
    func testMixedEExpansionDoesNotCollapseLiteralParameterPairs() throws { try compare("mixed-e-double-parameter") }
    func testPredefinedAndGeneratedAdaptersUseCurrentUseXDefinition() throws { try compare("usex-override") }
    func testDefinitionPrefixesReachTheExpansionAssignment() throws { try compare("prefixed-usex") }
    func testPredefinedEmptyVariantsKeepExpandedValuesAndBranchLaziness() throws { try compare("empty-forms") }
    func testEmptyVariantsResolveTheirCurrentBaseWithinGroups() throws { try compare("empty-redefinition") }
    func testGlobalExpandedTokenValuePreservesAssignmentAndCurrentBaseSemantics() throws {
        try compare("global-expanded-value")
    }

    func testInvalidConversionsAndExpansionErrorsRemainErrors() throws {
        for (name, diagnostic) in [
            ("bare-parameter", "Undefined parameter in macro definition"),
            ("invalid-conversion", "Unsupported expl3 variant"),
            ("undefined-expansion", "Undefined control sequence"),
            ("ninth-conversion", "An argument adapter may convert at most eight arguments"),
            ("declaration-hook", "Pending afterassignment is unsupported during expl3 x variant generation"),
            ("declaration-globaldefs", "Nonzero globaldefs is unsupported during expl3 x variant generation")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: "{article}", with: "{baren}")
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        }
    }
}
