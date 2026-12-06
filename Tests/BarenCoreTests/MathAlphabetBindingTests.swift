import Foundation
import XCTest
@testable import BarenCore

final class MathAlphabetBindingTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable {
            let exit: Int
            let trace: [String]
            let paintedFonts: [String]?
        }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/math-alphabet-bindings")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#],
                fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-MA:") }, expected.trace, name)
            let fonts = Set(result.document.pages.flatMap { $0.runs.compactMap(\.texFont) }).sorted()
            XCTAssertEqual(fonts, try XCTUnwrap(expected.paintedFonts), name)
        }
    }

    func testNewSymbolFontAlphabet() throws { try compare("new-symbol.tex") }
    func testOrdinaryCommandCanBeReplacedBySymbolAlphabet() throws { try compare("ordinary-replacement.tex") }
    func testRobustCommandCanBeReplacedBySymbolAlphabet() throws { try compare("robust-replacement.tex") }
    func testWrapperCanBeReplacedBySymbolAlphabet() throws { try compare("wrapper-replacement.tex") }
    func testRepeatedSymbolBindingUsesNewFamily() throws { try compare("repeated-symbol.tex") }
    func testIndependentAlphabetCanBecomeSymbolBinding() throws { try compare("alphabet-to-symbol.tex") }
    func testSymbolBindingCanBecomeIndependentAlphabet() throws { try compare("symbol-to-alphabet.tex") }
    func testUsedAlphabetRetainsItsNewFontAfterRedeclaration() throws { try compare("used-alphabet-redeclare.tex") }
    func testRegisteredAlphabetSurvivesPublicWrapperReplacement() throws { try compare("public-command-replaced.tex") }
    func testSetMathAlphabetUpdatesAnAlreadyUsedFamily() throws { try compare("set-used-alphabet.tex") }
    func testRedeclarationResetsBoldVersion() throws { try compare("redeclaration-resets-bold.tex") }
    func testRebindingDoesNotChangeAnotherSharedSymbolAlphabet() throws { try compare("shared-family-isolation.tex") }
    func testIndependentRedeclarationPreservesCurrentPublicWrapper() throws { try compare("public-wrapper-preserved.tex") }
    func testStoredPreambleBoxKeepsItsOriginalPhysicalFont() throws { try compare("preamble-box-keeps-original-font.tex") }

    func testOriginalRejectedDeclarationsRemainErrors() throws {
        for (name, reason) in [
            "negative/ordinary-math-alphabet.tex": "Math alphabet already defined",
            "negative/private-implementation.tex": "Math alphabet already defined",
            "negative/private-alphabet-replaced.tex": "Math alphabet already defined",
            "negative/unboxed-preamble.tex": "Math before begin of document",
            "negative/unknown-symbol.tex": "Unknown symbol font"
        ] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }

    func testSetMathAlphabetOnSharedSymbolFontRemainsExplicitlyUnsupported() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": input("unsupported/set-symbol-alphabet.tex"), "probe.cls": ""])) { error in
            XCTAssertTrue(String(describing: error).contains("SetMathAlphabet on a symbol-font alphabet is unsupported"),
                          String(describing: error))
        }
    }
}
