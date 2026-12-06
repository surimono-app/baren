import Foundation
import XCTest
@testable import BarenCore

final class ExplClistMutationTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-clist-mutations")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-CLIST-MUT:") },
                           expected.trace, name)
        }
    }

    func testConcatEmptyAndAlias() throws { try compare("concat-empty-and-alias.tex") }
    func testEmptyConditionAliases() throws { try compare("empty-condition-aliases.tex") }
    func testNamedAndValueVariants() throws { try compare("named-and-value-variants.tex") }
    func testPutAssignmentHooks() throws { try compare("put-assignment-hooks.tex") }
    func testPutCurrentFunctions() throws { try compare("put-current-functions.tex") }
    func testPutHookChangesSource() throws { try compare("put-hook-changes-source.tex") }
    func testPutOrder() throws { try compare("put-order.tex") }
    func testRemoveAssignmentHook() throws { try compare("remove-assignment-hook.tex") }
    func testRemoveOccurrences() throws { try compare("remove-occurrences.tex") }
    func testRemoveScope() throws { try compare("remove-scope.tex") }
    func testRemoveTokenIdentity() throws { try compare("remove-token-identity.tex") }
    func testRemoveValueVariants() throws { try compare("remove-value-variants.tex") }
    func testSavedLatexSelectors() throws { try compare("saved-latex-selectors.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope-and-globaldefs.tex") }
    func testSetNormalization() throws { try compare("set-normalization.tex") }
    func testSetParameterTokens() throws { try compare("set-parameter-tokens.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/invalid-target.tex": "Expected a control sequence or active character",
            "negative/undefined-name.tex": "Invalid csname token",
            "negative/remove-parameter.tex": "parameter"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }
    func testOriginalValidComplexRemovalIsExplicitlyUnsupported() throws {
        for name in ["remove-comma-item", "remove-empty-item", "remove-space-item"] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input("unsupported/" + name + ".tex"), "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Complex comma-list removal is unsupported") == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }

}
