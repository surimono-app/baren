import Foundation
import XCTest
@testable import BarenCore

final class ExplIntegerFunctionsTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-integer-functions")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-INT-FN:") },
                           expected.trace, name)
        }
    }

    func testComparisonForms() throws { try compare("comparison-forms.tex") }
    func testComparisonIndependentForms() throws { try compare("comparison-independent-forms.tex") }
    func testComparisonNoAssignment() throws { try compare("comparison-no-assignment.tex") }
    func testComparisonPredicates() throws { try compare("comparison-predicates.tex") }
    func testComparisonSavedPrimitives() throws { try compare("comparison-saved-primitives.tex") }
    func testBreakAndNesting() throws { try compare("break-and-nesting.tex") }
    func testCurrentBaseAndTokenAliases() throws { try compare("current-base-and-token-aliases.tex") }
    func testMinMax() throws { try compare("min-max.tex") }
    func testNoAssignment() throws { try compare("no-assignment.tex") }
    func testProtectedCallback() throws { try compare("protected-callback.tex") }
    func testSavedPrimitives() throws { try compare("saved-primitives.tex") }
    func testSpaceAlias() throws { try compare("space-alias.tex") }
    func testStepAscending() throws { try compare("step-ascending.tex") }
    func testStepCurrentCallback() throws { try compare("step-current-callback.tex") }
    func testStepDescendingAndEmpty() throws { try compare("step-descending-and-empty.tex") }
    func testStepExpressionSnapshot() throws { try compare("step-expression-snapshot.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/comparison-overflow.tex": "Integer expression arithmetic overflow",
            "negative/comparison-relation.tex": "Invalid ifnum comparison",
            "negative/min-max-overflow.tex": "Integer expression arithmetic overflow",
            "negative/step-overflow.tex": "Integer expression arithmetic overflow",
            "negative/undefined-operand.tex": "Undefined control sequence",
            "negative/zero-step.tex": "Integer step cannot be zero"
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
    func testOriginalValidLargeIterationExceedsTheExecutionLimit() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("unsupported/large-iteration.tex"), "probe.cls": ""], engineProfile: profile)) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("TeX execution limit exceeded") == true,
                              String(describing: error))
            }
        }
    }

}
