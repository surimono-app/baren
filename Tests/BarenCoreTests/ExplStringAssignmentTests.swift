import Foundation
import XCTest
@testable import BarenCore

final class ExplStringAssignmentTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-string-assignment")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-STR-EQ:") },
                           expected.trace, name)
        }
    }

    func testAssignmentHooksAndSavedLet() throws { try compare("assignment-hooks-and-saved-let.tex") }
    func testCapturedAndCurrentBase() throws { try compare("captured-and-current-base.tex") }
    func testMacroMeaning() throws { try compare("macro-meaning.tex") }
    func testProtectedExpansion() throws { try compare("protected-expansion.tex") }
    func testSavedGlobal() throws { try compare("saved-global.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope-and-globaldefs.tex") }
    func testUndefinedSource() throws { try compare("undefined-source.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/invalid-target.tex": "Expected a control sequence or active character",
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
