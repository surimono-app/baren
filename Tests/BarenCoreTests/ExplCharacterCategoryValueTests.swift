import Foundation
import XCTest
@testable import BarenCore

final class ExplCharacterCategoryValueTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-char-catcode-values")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func reference(_ name: String) throws -> Reference.Case {
        let observations = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        return try XCTUnwrap(observations.cases[name])
    }

    private func compare(_ name: String) throws {
        let expected = try reference(name)
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CATVALUE:") },
                           expected.trace, name)
        }
    }

    func testOriginalExpandableLongMeaning() throws { try compare("01-original-meaning.tex") }
    func testGroupingAndIntegerExpressions() throws { try compare("02-group-and-integer-expression.tex") }
    func testSavedAliasAndPublicReplacement() throws { try compare("03-saved-value-alias.tex") }
    func testCurrentIntegerEvaluator() throws { try compare("04-current-integer-evaluator.tex") }
    func testCurrentCategoryPrimitiveAlias() throws { try compare("05-current-category-primitive-alias.tex") }
    func testSavedThePrimitive() throws { try compare("06-saved-the-primitive.tex") }
    func testReadDoesNotConsumeAnAssignmentCallback() throws { try compare("07-no-assignment-side-effects.tex") }
    func testSaveAndRestoreUsedByPackageCode() throws { try compare("08-save-and-restore-categories.tex") }
    func testAlreadyTokenizedInputKeepsItsCategory() throws { try compare("09-tokenized-input-retains-category.tex") }
    func testProtectedSetterWaitsForExecution() throws { try compare("11-protected-setter-raw-argument.tex") }
    func testSpaceTokenization() throws { try compare("12-space-tokenization.tex") }
    func testSuperscriptTokenization() throws { try compare("13-superscript-tokenization.tex") }
    func testControlSequenceNameTokenization() throws { try compare("14-letter-control-sequence-tokenization.tex") }

    func testNegativeCharacterCodeRetainsItsDiagnostic() throws {
        let name = "10-rejected-negative-code.tex"
        XCTAssertNotEqual(try reference(name).exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("Invalid character code"), String(describing: error))
            }
        }
    }
}
