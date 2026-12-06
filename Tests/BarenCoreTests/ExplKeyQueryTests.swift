import Foundation
import XCTest
@testable import BarenCore

final class ExplKeyQueryTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-key-queries")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-KEY-QUERY:") },
                           expected.trace, name)
        }
    }

    private func reject(_ boundaries: [String: String]) throws {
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

    func testExistingCodeAndUnknownDoNotImplyOtherKeys() throws { try compare("existence.tex") }
    func testLiteralPathsAndSecondArgumentExpansion() throws { try compare("paths.tex") }
    func testRootAndLeadingSlashKeysRemainIndependent() throws { try compare("root-paths.tex") }
    func testDeletionAndRedefinitionRespectGroups() throws { try compare("deletion-scope.tex") }
    func testDeletionClearsValidationMetadata() throws { try compare("validation-reset.tex") }
    func testChoiceChildrenOutliveParentDeletion() throws { try compare("choice-children.tex") }
    func testGeneratedChoicesRemainIndependentAndLastDuplicateWins() throws { try compare("generated-choices.tex") }
    func testBooleanChildrenExistAndIgnoreTheirValue() throws { try compare("boolean-children.tex") }
    func testBooleanChildrenCallTheCurrentSetter() throws { try compare("boolean-current-setter.tex") }
    func testLegacyChildrenCallTheCurrentSetter() throws { try compare("legacy-current-setter.tex") }
    func testBooleanDeclarationCallsTheCurrentConstructor() throws { try compare("boolean-current-constructor.tex") }
    func testBooleanConstructorSeesOldKeyAndReturnsBeforeRegistration() throws { try compare("boolean-constructor-reentry.tex") }
    func testBooleanDeclarationCallsTheCurrentExistenceFunction() throws { try compare("boolean-current-existence.tex") }
    func testConstructorAssignmentHookRunsBeforeBooleanKeyRegistration() throws { try compare("boolean-constructor-hook.tex") }
    func testChoiceValuesAreStringifiedAndTrimmedWithoutExpansion() throws { try compare("choice-value-tokens.tex") }
    func testSlashChoicesUseCanonicalPathsThroughParentAndChild() throws { try compare("choice-slash-value.tex") }
    func testPredicateAliasesAndCurrentVariantBases() throws { try compare("predicate-and-alias.tex") }
    func testSelectorsUseTheCurrentExpl3Helpers() throws { try compare("selector-helpers.tex") }
    func testUndefinedNamesAreStringifiedWithoutExpansion() throws { try compare("undefined-query.tex") }
    func testExpandableQueriesDoNotConsumeAssignmentHooks() throws { try compare("query-pending-hook.tex") }

    func testReferenceRejectedPropertyValue() throws {
        try reject(["negative/deletion-value.tex": "undefine: does not take a value"])
    }
    func testOuterAssignmentHookOnBooleanDeclarationRemainsUnsupported() throws {
        try reject(["negative/boolean-declaration-hook.tex": "Pending afterassignment is unsupported for boolean key declaration"])
    }
    func testOriginalValidParserHooksRemainExplicitlyUnsupported() throws {
        try reject([
            "negative/afterassignment.tex": "Pending afterassignment is unsupported for key deletion",
            "negative/globaldefs.tex": "Nonzero globaldefs is unsupported"
        ])
    }
}
