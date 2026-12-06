import Foundation
import XCTest
@testable import BarenCore

final class ExplClistClearTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-clist-clear")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-CLIST:") },
                           expected.trace, name)
        }
    }

    func testAssignmentHooks() throws { try compare("assignment-hooks.tex") }
    func testCapturedAliases() throws { try compare("captured-aliases.tex") }
    func testClearNewCurrentFunctions() throws { try compare("clear-new-current-functions.tex") }
    func testClearNewHooks() throws { try compare("clear-new-hooks.tex") }
    func testClearNewScope() throws { try compare("clear-new-scope.tex") }
    func testGlobalClearAlias() throws { try compare("global-clear-alias.tex") }
    func testNamedMap() throws { try compare("named-map.tex") }
    func testPositiveGlobaldefs() throws { try compare("positive-globaldefs.tex") }
    func testProtectedExpansion() throws { try compare("protected-expansion.tex") }
    func testSavedLet() throws { try compare("saved-let.tex") }
    func testScope() throws { try compare("scope.tex") }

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
