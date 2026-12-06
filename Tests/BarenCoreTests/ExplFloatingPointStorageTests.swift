import Foundation
import XCTest
@testable import BarenCore

final class ExplFloatingPointStorageTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-fp-storage")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-FP:") },
                           expected.trace, name)
        }
    }

    func testNewVariablesAndConstantTokens() throws { try compare("new-and-constants.tex") }
    func testNamedVariants() throws { try compare("named-variants.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope-and-globaldefs.tex") }
    func testZeroOrCreate() throws { try compare("zero-new.tex") }
    func testExistence() throws { try compare("existence.tex") }
    func testCurrentConstructorAndZeroValue() throws { try compare("current-constructor.tex") }
    func testCapturedCopyAndCurrentZero() throws { try compare("captured-copy-and-current-zero.tex") }
    func testAssignmentHookOrder() throws { try compare("assignment-hook.tex") }
    func testCopySourceMeaning() throws { try compare("copy-source-meaning.tex") }
    func testProtectedExpansion() throws { try compare("protected-storage.tex") }
    func testZeroOrCreateUsesCurrentBranches() throws { try compare("current-zero-new-branches.tex") }
    func testSavedAssignmentPrimitives() throws { try compare("saved-primitives.tex") }

    func testInvalidConstructorsRemainErrors() throws {
        let cases = [
            "negative/duplicate.tex": "Control sequence already defined",
            "negative/reserved-temp.tex": "Control sequence already defined",
            "negative/invalid-target.tex": "Control sequence already defined",
            "negative/undefined-name.tex": "Invalid csname token",
            "negative/protected-undefined-target.tex": "Undefined control sequence"
        ]
        for (name, reason) in cases.sorted(by: { $0.key < $1.key }) {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }

    func testFormerDecimalBoundaryNowReadsStoredZero() throws { try compare("unsupported-decimal.tex") }

    func testStorageDoesNotPretendToEvaluateGeneralFloatingPointExpressions() throws {
        let cases = ["unsupported-expression.tex": "fp_set:Nn"]
        for (name, command) in cases {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(command), String(describing: error))
            }
        }
    }
}
