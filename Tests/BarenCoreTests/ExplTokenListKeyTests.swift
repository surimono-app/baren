import Foundation
import XCTest
@testable import BarenCore

final class ExplTokenListKeyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-token-list-keys")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-KEY-TL:") },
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

    func testLocalAndGlobalNAndCProperties() throws { try compare("scope.tex") }
    func testNamedTargetIsFixedAtDeclarationWithoutExpandingValue() throws { try compare("named-binding.tex") }
    func testCurrentSetterIsLookedUpAtApplication() throws { try compare("current-setter.tex") }
    func testCurrentConstructorRunsForUndefinedTargets() throws { try compare("current-constructor.tex") }
    func testConstructorCanCallPreviousKeyDefinition() throws { try compare("constructor-reentry.tex") }
    func testConstructorSeesAndRestoresDeclarationContext() throws { try compare("constructor-context.tex") }
    func testConstructorCanRedirectTheRegistrationPath() throws { try compare("constructor-path-change.tex") }
    func testKeyRedefinitionRestoresAtGroupBoundary() throws { try compare("key-definition-scope.tex") }
    func testRelaxTargetEmptyValueAndSelfReferentialValue() throws { try compare("relax-default.tex") }
    func testInitialAndDefaultValuesPreserveGroupedPunctuation() throws { try compare("initial-default.tex") }
    func testLiteralTargetIsNotRejectedUntilApplication() throws { try compare("literal-target-declaration.tex") }

    func testExpandedLocalAndGlobalSettersForBothTargetForms() throws {
        try compare("expanded-scope.tex")
    }

    func testExpandedKeysBindTheTargetEarlyAndResolveTheSetterAtUse() throws {
        try compare("expanded-current-setter.tex")
        try compare("expanded-values.tex")
    }

    func testLiteralAndExpandedValuesCanShareAKeySet() throws {
        try compare("expanded-literal.tex")
    }

    func testOriginalRejectedInputsRemainErrors() throws {
        try reject([
            "negative/undefined-name.tex": "Invalid csname token",
            "negative/invalid-target-application.tex": "Expected a control sequence or active character"
        ])
    }

    func testOriginalValidAssignmentHooksAndGlobaldefsAreExplicitlyUnsupported() throws {
        // The modeled parser does not reproduce the original parser's scratch
        // assignments. These inputs are valid in TeX and are not success cases.
        try reject([
            "negative/after-define.tex": "Pending afterassignment is unsupported for token-list key declaration",
            "negative/after-set.tex": "Pending afterassignment is unsupported for token-list key application",
            "negative/constructor-pending-hook.tex": "Pending afterassignment is unsupported for token-list key registration",
            "negative/setter-pending-hook.tex": "Pending afterassignment is unsupported for token-list key context restoration",
            "negative/globaldefs.tex": "Nonzero globaldefs is unsupported"
        ])
    }
}
