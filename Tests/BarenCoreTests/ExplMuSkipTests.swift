import Foundation
import XCTest
@testable import BarenCore

final class ExplMuSkipTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-muskip")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-MUSKIP") },
                           expected.trace, name)
        }
    }

    func testAllocatedRegistersHaveIndependentValues() throws { try compare("allocation.tex") }
    func testCurrentCheckerAndAllocatorThroughSavedWrapper() throws { try compare("current-helpers.tex") }
    func testProtectedExpansionAndAllocationHookOrder() throws { try compare("protected-and-hook.tex") }
    func testGlobalNamesLocalValuesAndNegativeGlobaldefs() throws { try compare("scope.tex") }
    func testActiveCharacterAllocation() throws { try compare("active-target.tex") }
    func testNamedConstructionUsesCurrentBase() throws { try compare("named-variants.tex") }
    func testPositiveGlobaldefs() throws { try compare("positive-globaldefs.tex") }
    func testAllocationHooksCanChangeTheChosenRegister() throws { try compare("allocator-hook.tex") }
    func testCurrentAllocationRoutineAndBounds() throws { try compare("allocator-current.tex") }
    func testCheckerAssignmentsConsumePendingHook() throws { try compare("checker-assignment.tex") }
    func testLastAvailableRegister() throws { try compare("last-register.tex") }
    func testExpressionArithmeticAndIndependentValueCopies() throws { try compare("operations-values.tex") }
    func testAssignmentScopeAndGlobaldefs() throws { try compare("operations-scope.tex") }
    func testNameAndValueVariants() throws { try compare("operations-variants.tex") }
    func testExistencePredicatesAndSavedAliases() throws { try compare("operations-existence.tex") }
    func testClearingOrCreatingRegisters() throws { try compare("operations-zero-new.tex") }
    func testAssignmentAndConstantConstructionHookOrder() throws { try compare("operations-hooks.tex") }
    func testProtectedSettersAndExpandableEvaluation() throws { try compare("operations-protection.tex") }
    func testSavedPrimitivesRemainUsableAfterRedefinition() throws { try compare("operations-saved-primitives.tex") }
    func testValueReadersRetainTheirDimensionAliases() throws { try compare("operations-value-aliases.tex") }
    func testCurrentSettersAndConstantEvaluation() throws { try compare("operations-current-helpers.tex") }
    func testReservedConstantsScratchRegistersAndNextAllocation() throws { try compare("operations-reserved.tex") }
    func testPreloadedMathGlueValuesAreIsolatedBetweenJobs() throws {
        try compare("operations-job-values.tex")
        try compare("operations-reserved.tex")
    }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/allocation-limit.tex": "No room for a new",
            "negative/duplicate-register.tex": "Control sequence already defined",
            "negative/existing-macro.tex": "Control sequence already defined",
            "negative/named-duplicate.tex": "Control sequence already defined",
            "negative/undefined-name.tex": "Invalid csname token",
            "negative/operations-division-zero.tex": "Integer expression division by zero",
            "negative/operations-duplicate-constant.tex": "Control sequence already defined",
            "negative/operations-overflow.tex": "Expected a math unit (mu)",
            "negative/operations-undefined-source.tex": "Expected a dimension coefficient",
            "negative/operations-unit-mismatch.tex": "Expected a math unit (mu)"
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
}
