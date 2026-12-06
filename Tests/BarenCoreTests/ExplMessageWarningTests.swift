import Foundation
import XCTest
@testable import BarenCore

final class ExplMessageWarningTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String]; let warnings: [String]; let errors: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-message-warnings")
    }

    private func check(_ name: String, unsupported: String? = nil) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        for profile in [BarenEngineProfile.standard, .dvi] {
            if expected.exit == 0 && unsupported == nil {
                let result = try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-WARNING:") },
                               expected.trace, name)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("Package probe Warning:") },
                               expected.warnings, name)
            } else {
                let reason = try unsupported ?? XCTUnwrap(expected.errors.first).replacingOccurrences(of: "! ", with: "")
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }

    func testLiteralArgumentsAreStringifiedAndExecutionContinues() throws { try check("literal-arguments.tex") }
    func testExpandedArgumentsAreExpandedBeforeStringification() throws { try check("expanded-arguments.tex") }
    func testProtectedArgumentsRemainLiteral() throws { try check("protected-argument.tex") }
    func testFourArgumentsReachTheWarningTemplate() throws { try check("four-arguments.tex") }
    func testProtectedCallsAndSavedWrappersUseCurrentBase() throws { try check("protected-and-aliases.tex") }
    func testWarningOutputDoesNotCallRedefinedLaTeXTwoHelpers() throws { try check("independent-output.tex") }
    func testWrappedLanguageWarningRetainsCanonicalText() throws { try check("lipsum-language-template.tex") }
    func testOutputNewlineCharacterIsTemporaryAndDoesNotChangeArgumentExpansion() throws {
        try check("newline-character.tex")
    }
    func testUndefinedWarningStillReportsAnError() throws { try check("unknown-message.tex") }
    func testPendingAssignmentHookRemainsExplicitlyUnsupported() throws {
        try check("pending-hook.tex", unsupported: "Pending afterassignment is unsupported for expl3 warnings")
    }
}
