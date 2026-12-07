import Foundation
import XCTest
@testable import BarenCore

final class ExplCharacterCategoryHelperTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-char-catcode-helpers")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func reference(_ name: String) throws -> Reference.Case {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        return try XCTUnwrap(reference.cases[name])
    }

    private func compare(_ name: String) throws {
        let expected = try reference(name)
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CATHELP:") }, expected.trace, name)
        }
    }

    func testProtectedLongMeaningsAndAssignedCategories() throws {
        try compare("01-meanings-and-categories.tex")
    }

    func testLocalRestorationAndExplicitGlobalAssignment() throws {
        try compare("02-local-global-scope.tex")
    }

    func testPositiveAndNegativeGlobaldefs() throws {
        try compare("03-globaldefs.tex")
    }

    func testCallbacksRunOnceAfterThePrimitiveAssignment() throws {
        try compare("04-afterassignment.tex")
    }

    func testSavedAliasesUseCurrentGeneralSetter() throws {
        try compare("05-saved-aliases-current-setter.tex")
    }

    func testProtectedExpansionAndLongArguments() throws {
        try compare("06-protected-expansion-and-long.tex")
    }

    func testCharacterControlNamesRemainUnexpanded() throws {
        try compare("07-control-symbol-names.tex")
    }

    func testPrimitiveAliasesRetainSavedMeaningAfterPublicReplacement() throws {
        try compare("11-saved-primitive-aliases.tex")
    }

    func testOriginalRejectedControlWordsDoNotReachLaterCode() throws {
        for name in ["08-invalid-superscript-word.tex", "09-invalid-other-word.tex", "10-invalid-space-word.tex"] {
            let expected = try reference(name)
            XCTAssertNotEqual(expected.exit, 0, name)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let report = try TeXEngine.inspect(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
                XCTAssertEqual(report.status, .failed, name)
                XCTAssertEqual(report.diagnostics.last?.reason, "Expected a single-character constant", name)
                XCTAssertEqual(report.messages.filter { $0.hasPrefix("CATHELP:") }, expected.trace, name)
            }
        }
    }
}
