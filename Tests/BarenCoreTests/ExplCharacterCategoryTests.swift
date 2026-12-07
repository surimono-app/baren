import Foundation
import XCTest
@testable import BarenCore

final class ExplCharacterCategoryTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-char-catcodes")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func reference(_ name: String) throws -> Reference.Case {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        return try XCTUnwrap(reference.cases[name])
    }

    private func compare(_ name: String) throws {
        let expected = try reference(name)
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("CAT:") }, expected.trace, name)
        }
    }

    func testProtectedLongMeaningAndGroupRestoration() throws {
        try compare("01-meaning-and-group.tex")
    }

    func testPositiveAndNegativeGlobaldefsRetainPrimitiveAssignmentScope() throws {
        try compare("02-globaldefs.tex")
    }

    func testPendingAssignmentCallbackSeesUpdatedCategoryOnce() throws {
        try compare("03-afterassignment.tex")
    }

    func testSavedWrapperUsesCurrentSetterIndependentlyOfPublicReplacement() throws {
        try compare("04-saved-alias-current-setter.tex")
    }

    func testUndefinedControlWordIsAnInvalidCharacterConstant() throws {
        let name = "05-undefined-control-word.tex"
        let expected = try reference(name)
        XCTAssertNotEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let report = try TeXEngine.inspect(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
            XCTAssertEqual(report.status, .failed, name)
            XCTAssertEqual(report.diagnostics.last?.reason, "Expected a single-character constant", name)
            XCTAssertEqual(report.messages.filter { $0.hasPrefix("CAT:") }, expected.trace, name)
        }
    }

    func testUndefinedControlSymbolNamesACharacterWithoutDefiningTheSymbol() throws {
        try compare("06-undefined-control-symbol.tex")
    }

    func testGlobalCategoryAssignmentDoesNotLeakIntoAnotherJob() throws {
        _ = try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{probe}\ExplSyntaxOn\global\char_set_catcode_letter:N ?\ExplSyntaxOff\begin{document}X\end{document}"#,
            "probe.cls": ""
        ])
        try compare("01-meaning-and-group.tex")
    }
}
