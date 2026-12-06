import Foundation
import XCTest
@testable import BarenCore

final class GlobalDefinitionsTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/global-definitions")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        var source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        if name == "macro-helper-scope" {
            // The original LaTeX format initializes the page counter before
            // any class is loaded. Baren installs that profile with its class.
            source = #"\documentclass{baren}"# + "\n" + source
                + "\n" + #"\begin{document}\end{document}"#
        }
        let result = try TeXEngine.evaluate(entry: name + ".tex", files: [name + ".tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN:") }, expected.cases[name]?.trace)
    }

    func testPositiveScopePersistsAcrossGroups() throws { try compare("positive") }
    func testNegativeScopeOverridesExplicitGlobalAndGdef() throws { try compare("negative") }
    func testOldValueControlsGlobaldefsAssignment() throws { try compare("self-assignment") }
    func testBoxScopeIsCapturedBeforeItsContents() throws { try compare("box-scope") }
    func testImplicitCsnameCreationRemainsLocal() throws { try compare("implicit-csname") }
    func testAliasesAndArithmeticUseTheEffectiveScope() throws { try compare("alias-and-arithmetic") }
    func testParametersCodesAndPrefixChains() throws { try compare("parameter-and-prefix") }
    func testFormatMacroAssignmentsRespectTheScope() throws { try compare("macro-helper-scope") }

    func testNonzeroGlobaldefsDoesNotMakeAnIllegalPrefixLegal() throws {
        for value in [-1, 0, 1] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                "main.tex": "\\globaldefs=\(value) \\global X"
            ])) { error in
                XCTAssertTrue(String(describing: error).contains("Invalid assignment after global prefix"))
            }
        }
    }

    func testModeledStateChangesAreDiagnosedWithoutRejectingOrdinaryOutput() throws {
        for command in [#"\newcounter{x}"#, #"\fontfamily{cmr}"#, #"\AddToHook{test}{X}"#,
                        #"\centering"#, #"\settowidth{\dimen0}{X}"#] {
            for value in [-1, 1] {
                XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
                    "main.tex": "\\globaldefs=\(value) " + command
                ])) { error in
                    XCTAssertTrue(String(describing: error).contains("Nonzero globaldefs is unsupported"))
                }
            }
        }
        XCTAssertEqual(try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"\globaldefs=1 \typeout{one}\globaldefs=-1 \typeout{two}"#
        ]).messages, ["one", "two"])
    }

    func testScopeDoesNotLeakBetweenEngineJobs() throws {
        _ = try TeXEngine.evaluate(entry: "a.tex", files: ["a.tex": #"\globaldefs=1 \def\persist{yes}"#])
        let result = try TeXEngine.evaluate(entry: "b.tex", files: [
            "b.tex": #"\typeout{\the\globaldefs}\ifdefined\persist\typeout{leaked}\else\typeout{fresh}\fi"#
        ])
        XCTAssertEqual(result.messages, ["0", "fresh"])
    }
}
