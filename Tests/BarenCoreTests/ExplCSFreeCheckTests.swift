import Foundation
import XCTest
@testable import BarenCore

final class ExplCSFreeCheckTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-cs-free-check")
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
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-CHECKER:") },
                           expected.trace, name)
        }
    }

    func testProtectedParameterAndReplacementText() throws { try compare("spec-parameters.tex") }
    func testLetSkipsImplicitSpacesAndOnlyOneAfterEquals() throws { try compare("let-spaces.tex") }
    func testMeaningLookupDoesNotCreateMissingNames() throws { try compare("spec-meaning.tex") }
    func testNonMacrosReturnTheScanStopToken() throws { try compare("spec-nonmacro.tex") }
    func testProtectedNamesKeepTheirTrailingSpaces() throws { try compare("spec-protect.tex") }
    func testFirstArrowAndCopiedSpecifier() throws { try compare("spec-markers.tex") }

    func testCurrentFreePredicateCanAllowReplacement() throws { try compare("checker-current-free.tex") }
    func testCurrentStopMeaningDeterminesAvailability() throws { try compare("checker-current-scan-stop.tex") }
    func testCurrentErrorHandlerCanReturn() throws { try compare("checker-current-message.tex") }
    func testFloatingPointAndMathGlueConstructorsUseCurrentPredicate() throws { try compare("constructors-current-free.tex") }
    func testCurrentTokenFormattersReachTheMessageHandler() throws { try compare("current-token-formatters.tex") }
    func testTokenFormattersRetainSavedPrimitiveMeanings() throws { try compare("saved-token-formatters.tex") }
    func testProtectionAndCurrentNamedVariant() throws { try compare("protected-and-named.tex") }
    func testFreeCheckDoesNotAssignOrCreateTheName() throws { try compare("no-assignment.tex") }
    func testMessageAssignmentsConsumePendingHookBeforeTheCopy() throws { try compare("message-assignment-hook.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/defined-target.tex": "Control sequence already defined",
            "negative/message-template.tex": "CUSTOM-CHECKER-ERROR:",
            "negative/undefined-name.tex": "Invalid csname token"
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
