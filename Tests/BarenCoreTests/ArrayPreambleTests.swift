import Foundation
import XCTest
@testable import BarenCore

final class ArrayPreambleTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/array-preamble")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compile(_ name: String, profile: BarenEngineProfile) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": input(name), "probe.cls": #"\arraycolsep5pt\tabcolsep6pt\arrayrulewidth.4pt\doublerulesep2pt"#], engineProfile: profile)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try compile(name, profile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-PREAM:") },
                           expected.trace, name)
        }
    }

    func testSimpleColumnsAndEmptyPreamble() throws { try compare("simple-columns") }
    func testRepeatedAndNestedColumnGroups() throws { try compare("repetition") }
    func testVerticalRulesAndRepeatedSeparators() throws { try compare("rules") }
    func testAtExpressionsAndEmptyInsertion() throws { try compare("at-expressions") }
    func testParagraphWidthTokensRemainDeferred() throws { try compare("paragraph-column") }
    func testMacroExpansionInColumnSpecifications() throws { try compare("expanded-preamble") }
    func testMathColumnHelpers() throws { try compare("math-columns") }
    func testProtectedInsertionTokensRemainProtected() throws { try compare("protected-insertion") }
    func testLocalStateAndSavedParserMeaning() throws { try compare("scope-and-alias") }
    func testCurrentColumnAndSeparationHelpers() throws { try compare("current-helpers") }
    func testAssignmentCallbackRunsBeforeColumnScanning() throws { try compare("assignment-callback") }
    func testCurrentErrorHandlerAndOriginalHelp() throws { try compare("error-callback") }

    func testGeneratedPreambleExecutesThroughOrdinaryAlignment() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            let text = try compile("physical-text", profile: profile).document.pages.flatMap(\.runs).map(\.text).joined()
            XCTAssertEqual(text.filter { "ABCDEFGH".contains($0) }, "ABCDEFGH")
            let ruled = try compile("physical-rules", profile: profile).document
            XCTAssertEqual(ruled.pages.flatMap(\.runs).map(\.text).joined().filter { "ABCD".contains($0) }, "ABCD")
            XCTAssertEqual(ruled.pages.flatMap(\.rules).count, 6)
        }
    }

    func testInvalidSpecificationsAndOuterAlignmentRemainDiagnostic() throws {
        for (name, reason) in [
            ("outer-physical-text", #"Unsupported control sequence \halign"#),
            ("outer-physical-rules", #"Unsupported control sequence \halign"#),
            ("unknown-column", "Illegal character in array arg"),
            ("missing-at-expression", "Missing @-exp in array arg"),
            ("missing-paragraph-width", "Missing p-arg in array arg")
        ] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try compile("negative/" + name, profile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
        }
    }
}
