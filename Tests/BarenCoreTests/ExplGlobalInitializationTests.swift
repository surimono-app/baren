import Foundation
import XCTest
@testable import BarenCore

final class ExplGlobalInitializationTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-global-initialization")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-INIT:") },
                           expected.trace, name)
        }
    }

    private func reject(_ boundaries: [String: String]) throws {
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

    func testIntegerAssignmentsAndNegativeGlobaldefsRestore() throws { try compare("integer-scope.tex") }
    func testIntegerAssignmentHooksObserveCompletedValues() throws { try compare("integer-hooks.tex") }
    func testIntegerOperationsRemainProtectedDuringEdef() throws { try compare("integer-protection.tex") }
    func testIntegerOperationsUseSavedPrimitives() throws { try compare("integer-primitives.tex") }
    func testGlobalClearAndCreationRespectGroupScope() throws { try compare("clear-scope.tex") }
    func testClearAndCreationRunRealAssignmentHooks() throws { try compare("clear-hooks.tex") }
    func testClearingAnExistingVariableUsesSavedPrimitives() throws { try compare("clear-primitives.tex") }
    func testNamedOperationsUseCurrentBaseAndPreserveValueTokens() throws { try compare("named-value.tex") }

    func testInvalidTargetsAndUndefinedNamesRemainErrors() throws {
        try reject([
            "negative/invalid-integer-target.tex": "Invalid assignment after global prefix",
            "negative/undefined-name.tex": "Invalid csname token"
        ])
    }

    func testOriginalValidIntegerOverflowRemainsExplicitlyUnsupported() throws {
        try reject(["negative/integer-overflow.tex": "Integer arithmetic overflow"])
    }
}
