import Foundation
import XCTest
@testable import BarenCore

final class ExplFloatingPointLiteralTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-fp-literals")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-FPL:") },
                           expected.trace, name)
        }
    }

    func testFiniteLiteralsAndDecimalRounding() throws { try compare("literals.tex") }
    func testExponentRangeRetainsCanonicalTokens() throws { try compare("range.tex") }
    func testSignsAndSpaces() throws { try compare("signed-spaced.tex") }
    func testExpandedMacrosAndValueCopies() throws { try compare("macros-and-copy.tex") }
    func testConstantCopiesAndSignedZero() throws { try compare("constant-copy.tex") }
    func testNamedAndValueVariants() throws { try compare("variants.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope.tex") }
    func testAssignmentCallbackSeesAssignedValue() throws { try compare("assignment-hook.tex") }
    func testProtectedAssignmentsSurviveExpansion() throws { try compare("protected-assignment.tex") }
    func testCurrentParser() throws { try compare("current-parser.tex") }
    func testCurrentSetter() throws { try compare("current-setter.tex") }
    func testSavedPrimitivesAndDecimalReader() throws { try compare("saved-primitives.tex") }
    func testLiteralExpressionReader() throws { try compare("expression-reader.tex") }
    func testExpandedTokenConstantsRetainValuesAndProtection() throws { try compare("token-constants-expanded.tex") }
    func testExpandedTokenConstantUsesCurrentBase() throws { try compare("token-constant-current-base.tex") }
    func testExpandedTokenConstantAssignmentHookOrder() throws { try compare("token-constant-assignment-hook.tex") }
    func testCharacterCodesRemainIndependentOfCategories() throws { try compare("character-categories.tex") }
    func testImplicitSpaceAlias() throws { try compare("space-alias.tex") }
    func testZeroRetainsSignWithLargeValidExponents() throws { try compare("zero-large-exponent.tex") }
    func testCurrentDecimalHelper() throws { try compare("current-decimal-helper.tex") }
    func testRoundingAtExponentBoundaryAndDistantStickyDigit() throws { try compare("rounding-boundaries.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let cases = [
            "negative/duplicate.tex": "Control sequence already defined",
            "negative/token-constant-duplicate.tex": "Control sequence already defined",
            "negative/exponent-overflow-positive.tex": "Number too big",
            "negative/exponent-overflow-negative.tex": "Number too big",
            "negative/invalid.tex": "Floating-point expressions beyond a finite scalar literal are unsupported",
            "negative/undefined.tex": "Undefined control sequence",
            "negative/overflow.tex": "Floating-point expressions beyond a finite scalar literal are unsupported",
            "unsupported/nonfinite-decimal.tex": "Nonfinite and tuple floating-point conversion is unsupported",
            "unsupported/nan-decimal.tex": "Nonfinite and tuple floating-point conversion is unsupported"
        ]
        try assertDiagnostics(cases)
    }

    func testGeneralExpressionsRemainExplicitlyUnsupported() throws {
        let cases = Dictionary(uniqueKeysWithValues:
            ["arithmetic", "function", "infinite", "nan", "tuple", "underflow"].map {
                ("unsupported/" + $0 + ".tex", "Floating-point expressions beyond a finite scalar literal are unsupported")
            })
        try assertDiagnostics(cases)
    }

    private func assertDiagnostics(_ cases: [String: String]) throws {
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
}
