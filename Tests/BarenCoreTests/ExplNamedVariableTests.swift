import Foundation
import XCTest
@testable import BarenCore

final class ExplNamedVariableTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-named-variables")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-NAMED:") },
                           expected.trace, name)
        }
    }

    func testNamedConstructorsPreserveTypeAndInitialValue() throws { try compare("construction.tex") }
    func testProtectionAndExpandedNames() throws { try compare("protection.tex") }
    func testGlobalCreationAndNegativeGlobaldefs() throws { try compare("scope.tex") }
    func testAssignmentHookOrder() throws { try compare("assignment-hook.tex") }
    func testCurrentBaseLookupAndCommaListAlias() throws { try compare("current-base.tex") }
    func testRelaxTargetCanBeAllocated() throws { try compare("relax-target.tex") }

    func testOccupiedTargetsAndUndefinedNamesRemainErrors() throws {
        let boundaries = [
            "negative/duplicate-token-list.tex": "Control sequence already defined",
            "negative/occupied-register.tex": "Control sequence already defined",
            "negative/undefined-name.tex": "Invalid csname token"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                              name + ": " + String(describing: error))
            }
        }
    }
}
