import Foundation
import XCTest
@testable import BarenCore

final class ClassOptionHandlerTests: XCTestCase {
    private struct Reference: Decodable {
        struct Observation: Decodable {
            let trace: [String]
            let expectedNativeDiagnostic: String?
        }
        let cases: [String: Observation]
    }

    private func compare(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/raw-class-options")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("handler-expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        // Unit checks isolate the original option-helper token protocol. The
        // standalone verifier keeps article and real typearea unchanged and
        // compares complete DVI pages using the pinned installed dependencies.
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + "/main.tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        if let diagnostic = row.expectedNativeDiagnostic {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        } else {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("RAW-CLASS:") }, row.trace)
        }
    }

    func testFullCurrentOptionSelectsHandlerAndKeyRemovesUnusedOption() throws { try compare("use-option-key-values") }
    func testOnlyFirstDuplicateIsRemovedAndMissingHandlerBecomesRelax() throws { try compare("use-option-remove-first") }
    func testUnusedKeyTrimsSpacesWithoutChangingHandlerName() throws { try compare("use-option-trim-key") }
    func testLiveHandlerAndUnusedListRestoreAtGroupEnd() throws { try compare("use-option-live-scope") }
    func testSavedAliasSurvivesPublicNameRedefinition() throws { try compare("use-option-saved-alias") }
    func testPendingAssignmentRunsBeforeCurrentOptionIsCaptured() throws { try compare("use-option-afterassignment") }
    func testRedefinedExpansionHelperSeparatesCapturedRemovalFromLiveHandler() throws { try compare("use-option-captured-removal") }
    func testPublicHelperIsRestrictedToThePreamble() throws { try compare("use-option-after-begin") }
    func testSavedOrdinaryMacroAliasRemainsUsableAfterBeginDocument() throws { try compare("use-option-saved-after-begin") }
}
