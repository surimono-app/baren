import Foundation
import XCTest
@testable import BarenCore

final class FileConditionalBranchTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/file-conditionals")

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let support = try String(contentsOf: fixtures.appendingPathComponent("exists.cfg"), encoding: .utf8)
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": support])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-FILE:") }, expected.cases[name + ".tex"]?.trace)
    }

    func testFoundBranchDefinesParameterMacros() throws { try compare("found-parameters") }
    func testAbsentBranchDefinesParameterMacros() throws { try compare("absent-parameters") }
    func testSuccessBranchRunsBeforeReadingInput() throws { try compare("input-parameters") }
    func testNestedConditionalsRemoveOneParameterLevelEach() throws { try compare("nested-parameters") }
    func testLocalDefinitionsRestore() throws { try compare("local-restoration") }
    func testExplicitGlobalDefinitionsSurvive() throws { try compare("global-definition") }
    func testOnlyTheSelectedBranchIsValidated() throws { try compare("unselected-invalid") }
    func testSelectedBranchCanBeSavedAndCalled() throws { try compare("captured-branch") }
    func testLiteralParameterTokensArePreserved() throws { try compare("literal-parameter") }
    func testInitialFloatConditionalIsKnownWhenSkipping() throws { try compare("false-float-branch") }
    func testFloatConditionalHasOrdinaryLocalScope() throws { try compare("float-flag-scope") }

    func testIllegalSelectedParametersStillFail() throws {
        for (command, file, yes, no) in [
            ("IfFileExists", "exists.cfg", #"\def\cb#1{#1}"#, ""),
            ("IfFileExists", "missing.cfg", "", #"\def\cb#1{#1}"#),
            ("InputIfFileExists", "exists.cfg", #"\def\cb#1{#1}"#, "")
        ] {
            let source = #"\documentclass{baren}\"# + command + "{" + file + "}{" + yes + "}{" + no + "}"
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "exists.cfg": ""])) {
                XCTAssertTrue(String(describing: $0).contains("Undefined parameter in macro definition"), String(describing: $0))
            }
        }
    }

    func testUnmodeledAssignmentHookIsRejectedBeforeLookup() {
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\afterassignment\relax\IfFileExists{exists.cfg}{}{}"#, "exists.cfg": ""])) {
            XCTAssertTrue(String(describing: $0).contains("Pending afterassignment during conditional file lookup"))
        }
    }
}
