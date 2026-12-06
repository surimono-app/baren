import Foundation
import XCTest
@testable import BarenCore

final class ExplMetaKeyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-meta-keys")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("META:") }, expected.trace, name)
        }
    }

    func test01DeclarationAndFixedValue() throws { try compare("01-declaration-and-fixed-value.tex") }

    func test02ParameterAndGroupedDelimiters() throws { try compare("02-parameter-and-grouped-delimiters.tex") }

    func test03DelayedValue() throws { try compare("03-delayed-value.tex") }

    func test04LiteralModuleTokens() throws { try compare("04-literal-module-tokens.tex") }

    func test05ParameterInModule() throws { try compare("05-parameter-in-module.tex") }

    func test06LocalRedefinitionAndDelete() throws { try compare("06-local-redefinition-and-delete.tex") }

    func test07CurrentCodeMeaning() throws { try compare("07-current-code-meaning.tex") }

    func test08CurrentDefinitionHelper() throws { try compare("08-current-definition-helper.tex") }

    func test09CurrentDefinitionHelperPriorCode() throws { try compare("09-current-definition-helper-prior-code.tex") }

    func test10CurrentParserAtUse() throws { try compare("10-current-parser-at-use.tex") }

    func test11CurrentParserAtDeclaration() throws { try compare("11-current-parser-at-declaration.tex") }

    func test12ActiveMetaDelimiters() throws { try compare("12-active-meta-delimiters.tex") }

    func test13KnownUnknownOrder() throws { try compare("13-known-unknown-order.tex") }

    func test14KnownFullPaths() throws { try compare("14-known-full-paths.tex") }

    func test15NestedMetaKnown() throws { try compare("15-nested-meta-known.tex") }

    func test16ChoiceContextNormal() throws { try compare("16-choice-context-normal.tex") }

    func test17CustomUnknownNormal() throws { try compare("17-custom-unknown-normal.tex") }

    func test18RecoverUnknownError() throws { try compare("18-recover-unknown-error.tex") }

    func test19BooleanLoadtimeReplacement() throws { try compare("19-boolean-loadtime-replacement.tex") }

    func test20ExtraPropertyTokens() throws { try compare("20-extra-property-tokens.tex") }

    func test21EmptyModuleAndList() throws { try compare("21-empty-module-and-list.tex") }

    func test22ValueParameterToken() throws { try compare("22-value-parameter-token.tex") }

    func test24KnownNegativeGlobaldefs() throws { try compare("24-known-negative-globaldefs.tex") }

    func test33CurrentInternalReentry() throws { try compare("33-current-internal-reentry.tex") }

    func test34KnownCurrentParser() throws { try compare("34-known-current-parser.tex") }

    func test37KnownPositiveGlobaldefsWrites() throws { try compare("37-known-positive-globaldefs-writes.tex") }

    func test39MetaThenTokenListCodeMeaning() throws { try compare("39-meta-then-token-list-code-meaning.tex") }
    func test41CurrentHelperRedirectedCode() throws { try compare("41-current-helper-redirected-code.tex") }
    func test42CurrentHelperBeforeBooleanReplacement() throws { try compare("42-current-helper-before-boolean-replacement.tex") }
    func test43NormalNoValueRuleAndDefault() throws { try compare("43-normal-no-value-rule-and-default.tex") }
    func test44CurrentCodeExistencePredicate() throws { try compare("44-current-code-existence-predicate.tex") }
    func test45TokenListMetaNoopConstructor() throws { try compare("45-token-list-meta-noop-constructor.tex") }
    func test46ChoiceMetaNoopConstructor() throws { try compare("46-choice-meta-noop-constructor.tex") }
    func test47BooleanMetaNoopConstructor() throws { try compare("47-boolean-meta-noop-constructor.tex") }
    func test48MetaThenBooleanCodeIdentity() throws { try compare("48-meta-then-boolean-code-identity.tex") }
    func test49CpnCurrentBaseDefinition() throws { try compare("49-cpn-current-base-definition.tex") }
    func test50SavedCpnCurrentBase() throws { try compare("50-saved-cpn-current-base.tex") }

    func test51TypedRequiredAfterCurrentConstructor() throws { try compare("51-typed-required-after-current-constructor.tex") }

    func test52EmptyModuleUnknownPath() throws { try compare("52-empty-module-unknown-path.tex") }
    func test53NestedNameUnknownModule() throws { try compare("53-nested-name-unknown-module.tex") }
    func test59CurrentKeyExecutionHelper() throws { try compare("59-current-key-execution-helper.tex") }
    func test60CurrentKeyCodeRoot() throws { try compare("60-current-key-code-root.tex") }
    func test61ChoiceInitialContext() throws { try compare("61-choice-initial-context.tex") }
    func test62ChoiceConstructorContext() throws { try compare("62-choice-constructor-context.tex") }
    func test63LongKeyListCompletes() throws { try compare("63-long-key-list-completes.tex") }
    func test64ChoiceNestedParameterMarkers() throws { try compare("64-choice-nested-parameter-markers.tex") }
    func test66CurrentKeyQueryPredicate() throws { try compare("66-current-key-query-predicate.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let rejected = [
            "30-missing-property-value.tex": "Missing key property value",
            "31-missing-second-argument.tex": "Text before begin of document",
            "32-invalid-parameter-number.tex": "Undefined parameter in macro definition",
            "54-boolean-default-after-current-constructor.tex": "Invalid value for key: alias",
            "55-default-clears-required-after-current-setter.tex": "Invalid value for key: alias",
            "65-choice-rejected-double-markers.tex": "Macro prefix does not match",
        ]
        for (name, reason) in rejected.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }

    func testUnimplementedOrdinaryParserStatesRemainExplicit() throws {
        let boundaries = [
            "25-definition-positive-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "26-definition-negative-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "28-definition-assignment-hook.tex": "Pending afterassignment is unsupported",
            "29-normal-assignment-hook.tex": "Pending afterassignment is unsupported",
            "38-normal-positive-globaldefs-writes.tex": "Nonzero globaldefs is unsupported",
            "56-constructor-changes-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "58-constructor-hook-observes-module.tex": "Pending afterassignment is unsupported for typed key requirement",
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }
}
