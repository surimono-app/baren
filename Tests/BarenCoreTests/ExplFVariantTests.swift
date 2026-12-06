import Foundation
import XCTest
@testable import BarenCore

final class ExplFVariantTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-f-variants")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("FVAR:") }, expected.trace, name)
        }
    }

    func test00PredefinedAdapterMeanings() throws { try compare("00-predefined-adapter-meanings.tex") }

    func test01HeadStopsBeforeTail() throws { try compare("01-head-stops-before-tail.tex") }

    func test02SecondArgumentAndUntouchedFirst() throws { try compare("02-second-argument-and-untouched-first.tex") }

    func test03LeadingSpaceStopper() throws { try compare("03-leading-space-stopper.tex") }

    func test05FirstGroupIsNotExpanded() throws { try compare("05-first-group-is-not-expanded.tex") }

    func test06ProtectedHeadExpands() throws { try compare("06-protected-head-expands.tex") }

    func test07NoexpandHeadAndTail() throws { try compare("07-noexpand-head-and-tail.tex") }

    func test08RelaxStopsExpansion() throws { try compare("08-relax-stops-expansion.tex") }

    func test10ExpandableVariantInEdef() throws { try compare("10-expandable-variant-in-edef.tex") }

    func test12ParameterMarkers() throws { try compare("12-parameter-markers.tex") }

    func test13CurrentBaseAndSavedVariant() throws { try compare("13-current-base-and-saved-variant.tex") }

    func test14CurrentAdapterAndSavedAdapter() throws { try compare("14-current-adapter-and-saved-adapter.tex") }

    func test16CurrentFContinuation() throws { try compare("16-current-f-continuation.tex") }

    func test18ExpNotFBeforeGeneration() throws { try compare("18-exp-not-f-before-generation.tex") }

    func test19MixedCEOVF() throws { try compare("19-mixed-c-e-o-V-f.tex") }

    func test20MixedXfAndFx() throws { try compare("20-mixed-xf-and-fx.tex") }

    func test21NineArgumentsConvertEighth() throws { try compare("21-nine-arguments-convert-eighth.tex") }

    func test26InvocationAssignmentHook() throws { try compare("26-invocation-assignment-hook.tex") }

    func test27InvocationGlobalPrefix() throws { try compare("27-invocation-global-prefix.tex") }

    func test31ExistingAdapterBeforeGeneration() throws { try compare("31-existing-adapter-before-generation.tex") }

    func test32MixedXfAssignmentHook() throws { try compare("32-mixed-xf-assignment-hook.tex") }

    func test33EmptyExpansionsWithTokenBoundary() throws { try compare("33-empty-expansions-with-token-boundary.tex") }

    func test34ProtectedEdefWithDefinedTail() throws { try compare("34-protected-edef-with-defined-tail.tex") }

    func test35NfIndependentOfFAdapterRestored() throws { try compare("35-nf-independent-of-f-adapter-restored.tex") }

    func test36ExpNotFAfterGenerationRestored() throws { try compare("36-exp-not-f-after-generation-restored.tex") }

    func test38ForwardBaseProtectionWithSafeValue() throws { try compare("38-forward-base-protection-with-safe-value.tex") }

    func test39ConditionalHeadWithoutNumberScan() throws { try compare("39-conditional-head-without-number-scan.tex") }

    func test40SpaceExpansionKeepsRemainingToken() throws { try compare("40-space-expansion-keeps-remaining-token.tex") }

    func test41PredefinedAdapterIgnoresGenerationHelper() throws { try compare("41-predefined-adapter-ignores-generation-helper.tex") }

    func test42InvocationGlobaldefs() throws { try compare("42-invocation-globaldefs.tex") }

    func test43FreshAdapterKeepsSavedExpandedPrimitive() throws { try compare("43-fresh-adapter-keeps-saved-expanded-primitive.tex") }

    func test44MixedXfCurrentUseX() throws { try compare("44-mixed-xf-current-use-x.tex") }

    func test45GenerationHelperLiteralParameter() throws { try compare("45-generation-helper-literal-parameter.tex") }

    func test46GenerationHelperProtectedMacro() throws { try compare("46-generation-helper-protected-macro.tex") }

    func test47EightFConversions() throws { try compare("47-eight-f-conversions.tex") }

    func test48BaseAlreadyHasFSignature() throws { try compare("48-base-already-has-f-signature.tex") }

    func test50GenerationHelperPrimitiveAlias() throws { try compare("50-generation-helper-primitive-alias.tex") }

    func test51ProtectedHeadInExpandedVariant() throws { try compare("51-protected-head-in-expanded-variant.tex") }

    func test52PrimitiveGenerationHelperWithMacroInput() throws { try compare("52-primitive-generation-helper-with-macro-input.tex") }

    func test53CurrentOHelperAtFAdapterGeneration() throws { try compare("53-current-o-helper-at-f-adapter-generation.tex") }

    func test54CurrentEHelperAtFAdapterGeneration() throws { try compare("54-current-e-helper-at-f-adapter-generation.tex") }

    func test55LongParagraphTail() throws { try compare("55-long-paragraph-tail.tex") }

    func test56MixedXfLiteralParameters() throws { try compare("56-mixed-xf-literal-parameters.tex") }

    func test57CurrentSavedExpandedAlias() throws { try compare("57-current-saved-expanded-alias.tex") }

    func testSol01RelaxFreshAdapter() throws { try compare("sol-01-relax-fresh-adapter.tex") }

    func testSol03FreshExplicitUndefinedAdapter() throws { try compare("sol-03-fresh-explicit-undefined-adapter.tex") }

    func testSol04ExplicitNfRelaxAdapter() throws { try compare("sol-04-explicit-nf-relax-adapter.tex") }

    func testInvalidCapturedParametersFailDuringGeneration() throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in [
            "sol-05-generation-capture-out-of-range.tex",
            "sol-06-generation-capture-trailing-marker.tex",
            "sol-09-generation-marker-zero.tex",
        ] {
            let expected = try XCTUnwrap(reference.cases[name])
            XCTAssertNotEqual(expected.exit, 0, name)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let report = try TeXEngine.inspect(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
                XCTAssertEqual(report.status, .failed, name)
                XCTAssertEqual(report.diagnostics.last?.reason, "Undefined parameter in macro definition", name)
                XCTAssertEqual(report.messages.filter { $0.hasPrefix("FVAR:") }, expected.trace, name)
            }
        }
    }

    func testUnbalancedCapturedGroupsFailDuringGeneration() throws {
        let name = "astra-01-current-protection-string.tex"
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertNotEqual(expected.exit, 0, name)
        XCTAssertTrue(expected.trace.isEmpty, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let report = try TeXEngine.inspect(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
            XCTAssertEqual(report.status, .failed, name)
            XCTAssertEqual(report.diagnostics.last?.reason, "Unbalanced group in expl3 argument protection", name)
            XCTAssertEqual(report.messages.filter { $0.hasPrefix("FVAR:") }, expected.trace, name)
        }
    }

    func testOriginalErrorsRemainErrors() throws {
        let cases = [
            "11-protected-variant-in-edef.tex": "Undefined control sequence",
            "29-invalid-N-to-f.tex": "Unsupported expl3 variant",
            "30-undefined-head.tex": "Undefined control sequence",
            "49-variant-signature-too-long.tex": "Variant signature is longer than its base",
        ]
        for (name, reason) in cases.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }

    func testUnimplementedGenerationStatesRemainExplicit() throws {
        let cases = [
            "22-nine-arguments-convert-ninth.tex": "An argument adapter may convert at most eight arguments",
            "23-declaration-positive-globaldefs.tex": "Nonzero globaldefs is unsupported during expl3 f variant generation",
            "25-declaration-assignment-hook.tex": "Pending afterassignment is unsupported during expl3 f variant generation",
            "37-negative-generation-observation-only.tex": "Nonzero globaldefs is unsupported during expl3 f variant generation",
        ]
        for (name, reason) in cases.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }
}
