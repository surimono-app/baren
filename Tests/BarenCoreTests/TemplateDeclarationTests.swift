import Foundation
import XCTest
@testable import BarenCore

final class TemplateDeclarationTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/template-declarations")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-TEMPLATE:") },
                           expected.trace, name)
        }
    }

    func testAfterassignmentInterface() throws { try compare("afterassignment-interface.tex") }
    func testAfterassignmentType() throws { try compare("afterassignment-type.tex") }
    func testCurrentPublicHelpers() throws { try compare("current-public-helpers.tex") }
    func testCustomValueType() throws { try compare("custom-value-type.tex") }
    func testEmptyInterface() throws { try compare("empty-interface.tex") }
    func testInterfaceAllTypes() throws { try compare("interface-all-types.tex") }
    func testInterfaceGroup() throws { try compare("interface-group.tex") }
    func testInterfaceKeyNormalization() throws { try compare("interface-key-normalization.tex") }
    func testInterfaceReplace() throws { try compare("interface-replace.tex") }
    func testInterfaceTypeExpansion() throws { try compare("interface-type-expansion.tex") }
    func testInterfaceUnvalidatedDefaults() throws { try compare("interface-unvalidated-defaults.tex") }
    func testReservedAndType() throws { try compare("reserved-and-type.tex") }

    func testGroupedTypesAndOverwrite() throws { try compare("grouped-types-and-overwrite.tex") }
    func testPositiveGlobaldefs() throws { try compare("positive-globaldefs.tex") }
    func testProtectedPublic() throws { try compare("protected-public.tex") }
    func testRecoverDuplicateKey() throws { try compare("recover-duplicate-key.tex") }
    func testImplicitTypeArguments() throws { try compare("implicit-type-arguments.tex") }

    func testInterfaceGroupedDelimiters() throws { try compare("interface-grouped-delimiters.tex") }

    func testCurrentInfoHandlers() throws { try compare("current-info-handlers.tex") }

    func testActiveComma() throws { try compare("active-comma.tex") }
    func testActiveEquals() throws { try compare("active-equals.tex") }
    func testCurrentKeyvalHelper() throws { try compare("current-keyval-helper.tex") }
    func testParserRecoveryOrder() throws { try compare("parser-recovery-order.tex") }
    func testSeqMapExpansion() throws { try compare("seq-map-expansion.tex") }
    func testSeqMapNesting() throws { try compare("seq-map-nesting.tex") }
    func testPropGetPutScope() throws { try compare("prop-get-put-scope.tex") }

    func testKeyvalExpansion() throws { try compare("keyval-expansion.tex") }
    func testKeyvalBlankAllowed() throws { try compare("keyval-blank-allowed.tex") }

    func testCurrentSeqHelper() throws { try compare("current-seq-helper.tex") }
    func testCurrentClistHelper() throws { try compare("current-clist-helper.tex") }

    func testCurrentDebugHelpers() throws { try compare("current-debug-helpers.tex") }
    func testCurrentRangeHelper() throws { try compare("current-range-helper.tex") }
    func testIntegerComparisonChains() throws { try compare("integer-comparison-chains.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative-keyval-blank.tex": "Blank key name",
            "negative-extra-equals.tex": "Misplaced equals sign",
            "negative-expandable-choice-type.tex": "key-type",
            "negative-arity.tex": "takes 1 argument",
            "negative-choice-argument.tex": "requires an argument",
            "negative-duplicate-key.tex": "appears twice",
            "negative-duplicate-type.tex": "already defined",
            "negative-empty-key.tex": "Unknown message",
            "negative-function-argument.tex": "requires an argument",
            "negative-instance-argument.tex": "requires an argument",
            "negative-missing-keytype.tex": "missing a key-type",
            "negative-reserved-choice.tex": "Unknown message",
            "negative-type-minus.tex": "Bad number of arguments",
            "negative-type-ten.tex": "Bad number of arguments",
            "negative-unknown-keytype.tex": "key-type",
            "negative-unknown-type.tex": "is unknown"
        ]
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

    func testTokenReplacementKeepsExplicitUnsupportedBoundaries() throws {
        let cases = [
            "unsupported-token-replacement.tex": "outside template colon normalization",
            "unsupported-colon-hook.tex": "pending assignment hook"
        ]
        for (name, reason) in cases {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }

    func testTemplateCodeIsAnExplicitUnsupportedBoundary() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": input("unsupported-code.tex"), "probe.cls": ""])) { error in
            XCTAssertTrue(String(describing: error).contains("Template code execution is unsupported"),
                          String(describing: error))
        }
    }
}
