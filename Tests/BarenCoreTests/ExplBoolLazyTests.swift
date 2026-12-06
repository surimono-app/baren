import Foundation
import XCTest
@testable import BarenCore

final class ExplBoolLazyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-bool-lazy")
    }

    private func check(_ name: String, rejection: String? = nil) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        for profile in [BarenEngineProfile.standard, .dvi] {
            if let rejection {
                XCTAssertEqual(expected.exit, 1, name)
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(rejection) == true,
                                  name + ": " + String(describing: error))
                }
            } else {
                XCTAssertEqual(expected.exit, 0, name)
                let result = try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-LAZY:") },
                               expected.trace, name)
            }
        }
    }

    func testTruthTables() throws { try check("truth-table.tex") }
    func testEveryConditionalFormSkipsUnselectedUndefinedOperands() throws { try check("short-circuit.tex") }
    func testUnselectedRecursiveOperandDoesNotExpand() throws { try check("unselected-recursion.tex") }
    func testNestedPredicatesAndBooleanExpressions() throws { try check("expressions.tex") }
    func testCurrentConditionalAndPredicateHelpersRemainIndependent() throws { try check("current-helpers.tex") }
    func testSavedFunctionsAndOtherFormsSurviveRedefinition() throws { try check("aliases-and-scope.tex") }
    func testLaTeXTwoBranchHelpersDoNotAffectExplThreeSelection() throws { try check("selector-helpers.tex") }
    func testSelectedInvalidAndOperandIsRejected() throws {
        try check("selected-invalid-and.tex", rejection: "Undefined control sequence")
    }
    func testSelectedInvalidOrOperandIsRejected() throws {
        try check("selected-invalid-or.tex", rejection: "Undefined control sequence")
    }
    func testMalformedBooleanOperatorIsRejected() throws {
        try check("invalid-expression.tex", rejection: "Expected && in Boolean expression")
    }
}
