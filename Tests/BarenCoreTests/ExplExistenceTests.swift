import Foundation
import XCTest
@testable import BarenCore

final class ExplExistenceTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-existence")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-EXISTS:") },
                           expected.trace, name)
        }
    }

    func testMacrosRegistersPrimitivesRelaxAndUndefinedNames() throws { try compare("meanings.tex") }
    func testNameExpansionDoesNotCreateMissingControlSequences() throws { try compare("named-expansion.tex") }
    func testNamedPredicatesAndSavedAliasesRemainIndependent() throws { try compare("named-independent.tex") }
    func testCapturedVariableAliasesKeepTheirOriginalMeaning() throws { try compare("alias-identity.tex") }
    func testCurrentStopMeaningIsComparedWithoutExpanding() throws { try compare("current-stop.tex") }
    func testSavedPrimitivesAfterRedefinition() throws { try compare("saved-primitives.tex") }
    func testPredicatesDoNotConsumeAssignmentCallbacks() throws { try compare("no-assignment.tex") }
    func testActiveAndOrdinaryCharacterTokens() throws { try compare("active-and-character.tex") }

    func testUndefinedControlSequenceInsideANameRemainsAnError() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("negative/undefined-name.tex"), "probe.cls": ""],
                engineProfile: profile)) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Invalid csname token") == true,
                              String(describing: error))
            }
        }
    }
}
