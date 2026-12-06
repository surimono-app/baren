import Foundation
import XCTest
@testable import BarenCore

final class ExplExpandedSetterTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-expanded-setters")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-EXP-SET:") },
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

    func testOneStepExpansionUnbracesTheLastArgument() throws { try compare("unbraced-once.tex") }
    func testProtectedTokensLongArgumentsAndEdef() throws { try compare("unbraced-protected-long.tex") }
    func testUnbracedExpansionDoesNotConsumeAssignmentHook() throws { try compare("unbraced-assignment.tex") }
    func testUnbracedExpansionUsesSavedPrimitive() throws { try compare("unbraced-saved-primitive.tex") }
    func testGlobalExpandedAssignmentPreservesProtectedAndParameterTokens() throws { try compare("global-expansion.tex") }
    func testGlobalAssignmentObeysNegativeGlobaldefs() throws { try compare("global-scope.tex") }
    func testXExpansionConsumesHookBeforeTargetAssignment() throws { try compare("global-assignment.tex") }
    func testGlobalVariantUsesCurrentBaseDefinition() throws { try compare("global-current-base.tex") }
    func testGlobalSetterUsesSavedDefinitionAndQuotingPrimitives() throws { try compare("global-saved-primitive.tex") }

    func testInvalidExpansionRemainsAnError() throws {
        try reject([
            "negative/global-single-parameter.tex": "Undefined parameter in macro definition",
            "negative/global-undefined.tex": "Undefined control sequence"
        ])
    }
}
