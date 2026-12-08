import Foundation
import XCTest
@testable import BarenCore

final class ExplControlSequenceKeyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-cs-keys")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("CSKEY:") }, expected.trace, name)
        }
    }

    func test01EightDefinitionProperties() throws { try compare("01-eight-definition-properties.tex") }
    func test02ChemistryFractionInitial() throws { try compare("02-chemistry-fraction-initial.tex") }
    func test03EmptyAndDefaultValues() throws { try compare("03-empty-and-default-values.tex") }
    func test04LocalGlobalAssignment() throws { try compare("04-local-global-assignment.tex") }
    func test05LocalDeclarationAndSavedKeyAction() throws { try compare("05-local-declaration-and-saved-key-action.tex") }
    func test06CurrentSetterAtAssignment() throws { try compare("06-current-setter-at-assignment.tex") }
    func test07CurrentBaseHelperAtDeclaration() throws { try compare("07-current-base-helper-at-declaration.tex") }
    func test08NamedTargetCapturedAtDeclaration() throws { try compare("08-named-target-captured-at-declaration.tex") }
    func test09CurrentConstructorAndPath() throws { try compare("09-current-constructor-and-path.tex") }
    func test10CurrentPrecompileAtAssignment() throws { try compare("10-current-precompile-at-assignment.tex") }
    func test11CurrentCodeRoot() throws { try compare("11-current-code-root.tex") }
    func test12ActiveTarget() throws { try compare("12-active-target.tex") }
    func test13PrefixDelimitersAndNestedGroups() throws { try compare("13-prefix-delimiters-and-nested-groups.tex") }
    func test14ProtectedAndExpandableResults() throws { try compare("14-protected-and-expandable-results.tex") }
    func test15SavedPublicDefineAndApply() throws { try compare("15-saved-public-define-and-apply.tex") }
    func test16TypedKeyReplacedWithDefinition() throws { try compare("16-typed-key-replaced-with-definition.tex") }
    func test17IdentityOfGeneratedAction() throws { try compare("17-identity-of-generated-action.tex") }
    func test25LongArgumentAndNestedDefinition() throws { try compare("25-long-argument-and-nested-definition.tex") }
    func test26NamedHelperCurrentBaseAndSavedAlias() throws { try compare("26-named-helper-current-base-and-saved-alias.tex") }
    func test27PrecompileCollectionDefersAssignment() throws { try compare("27-precompile-collection-defers-assignment.tex") }

    func test28UnprotectedSetterExpandsAtDeclaration() throws { try compare("28-unprotected-setter-expands-at-declaration.tex") }
    func test29ExtraGroupAndTailTokens() throws { try compare("29-extra-group-and-tail-tokens.tex") }
    func test30NoopConstructorKeepsExistingKey() throws { try compare("30-noop-constructor-keeps-existing-key.tex") }
    func test31RedirectedConstructorKeepsOldKey() throws { try compare("31-redirected-constructor-keeps-old-key.tex") }

    func testOriginalRejectedDefinitionsKeepDiagnostics() throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for (name, reason) in [
            ("18-rejected-invalid-parameter-order.tex", "Macro parameters must be numbered in order"),
            ("19-rejected-character-target-at-use.tex", "Expected a control sequence"),
            ("20-rejected-undefined-body-parameter.tex", "Undefined parameter in macro definition")
        ] {
            let job = EngineJob(project: .memory(["main.tex": .text(try input(name)), "probe.cls": .text("")]))
            XCTAssertThrowsError(try job.run("main.tex")) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
            // Invalid parameter text and target characters are accepted at
            // declaration and diagnosed only when the key action is applied.
            XCTAssertEqual(job.messages.filter { $0.hasPrefix("CSKEY:") }, reference.cases[name]?.trace, name)
        }
    }

    func testKnownAssignmentContextBoundariesRemainExplicit() throws {
        for (name, reason) in [
            ("21-boundary-positive-globaldefs.tex", "Nonzero globaldefs is unsupported"),
            ("22-boundary-negative-globaldefs.tex", "Nonzero globaldefs is unsupported"),
            ("23-boundary-definition-afterassignment.tex", "Pending afterassignment is unsupported"),
            ("24-boundary-application-afterassignment.tex", "Pending afterassignment is unsupported")
        ] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }
}
