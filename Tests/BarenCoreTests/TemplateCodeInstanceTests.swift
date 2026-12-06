import Foundation
import XCTest
@testable import BarenCore

final class TemplateCodeInstanceTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/template-code-instances")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("NEXT-TEMPLATE:") },
                           expected.trace, name)
        }
    }

    func test01AssignmentRegister() throws { try compare("01-assignment-register.tex") }
    func test02DeclarationScope() throws { try compare("02-declaration-scope.tex") }
    func test03DefaultsAndCopy() throws { try compare("03-defaults-and-copy.tex") }
    func test04DeferredRealValue() throws { try compare("04-deferred-real-value.tex") }
    func test06AssignmentInsertion() throws { try compare("06-assignment-insertion.tex") }
    func test07NestedInstances() throws { try compare("07-nested-instances.tex") }
    func test08RecoverBindingErrors() throws { try compare("08-recover-binding-errors.tex") }
    func test09InstanceGlobaldefs() throws { try compare("09-instance-globaldefs.tex") }
    func test10KeyOrderReference() throws { try compare("10-key-order-reference.tex") }
    func test11BindingScope() throws { try compare("11-binding-scope.tex") }
    func test12ScalarKeyTypes() throws { try compare("12-scalar-key-types.tex") }
    func test13ChoiceFunctionArguments() throws { try compare("13-choice-function-arguments.tex") }
    func test14InstanceKeyType() throws { try compare("14-instance-key-type.tex") }
    func test15InstanceCopyExistence() throws { try compare("15-instance-copy-existence.tex") }
    func test16InlineUseTemplate() throws { try compare("16-inline-use-template.tex") }
    func test17CurrentCodeHelpers() throws { try compare("17-current-code-helpers.tex") }
    func test18AssignmentTokenIdentity() throws { try compare("18-assignment-token-identity.tex") }
    func test20RecoverInstanceValues() throws { try compare("20-recover-instance-values.tex") }

    func test21DelayedIntegerAndHooks() throws { try compare("21-delayed-integer-and-hooks.tex") }
    func test22BooleanKeyReference() throws { try compare("22-boolean-key-reference.tex") }
    func test23GeneratorArguments() throws { try compare("23-generator-arguments.tex") }
    func test25KeyPropertiesScope() throws { try compare("25-key-properties-scope.tex") }
    func test27CurrentKeyPropertyHelpersScoped() throws { try compare("27-current-key-property-helpers-scoped.tex") }
    func test28ConditionalPropGetCurrentSetterScoped() throws { try compare("28-conditional-prop-get-current-setter-scoped.tex") }

    func test19SetTemplateKeys() throws { try compare("19-set-template-keys.tex") }
    func test29KnownKeysReturnUnused() throws { try compare("29-known-keys-return-unused.tex") }
    func test30KnownKeysNesting() throws { try compare("30-known-keys-nesting.tex") }
    func test31CurrentKnownKeyHelpers() throws { try compare("31-current-known-key-helpers.tex") }
    func test32KnownKeysActiveDelimiters() throws { try compare("32-known-keys-active-delimiters.tex") }
    func test33KnownKeysFullPaths() throws { try compare("33-known-keys-full-paths.tex") }
    func test34KnownKeysCurrentContextRestoration() throws { try compare("34-known-keys-current-context-restoration.tex") }
    func test35KeyPropertyConstructorOrder() throws { try compare("35-key-property-constructor-order.tex") }
    func test36ClistJoiningAndIntCases() throws { try compare("36-clist-joining-and-int-cases.tex") }
    func testKnownKeysRelativePrefix() throws { try compare("unsupported-known-keys-relative-prefix.tex") }
    func testKnownKeysAssignmentHook() throws { try compare("unsupported-known-keys-assignment-hook.tex") }
    func testKnownKeysGlobaldefs() throws { try compare("unsupported-known-keys-globaldefs.tex") }

    func test37DeferredInvalidDeclaration() throws { try compare("37-deferred-invalid-declaration.tex") }
    func test38KeyContextDeclarationMeta() throws { try compare("38-key-context-declaration-meta.tex") }
    func test39KeyContextCurrentIntegerReader() throws { try compare("39-key-context-current-integer-reader.tex") }
    func test40KnownKeysNegativeGlobaldefs() throws { try compare("40-known-keys-negative-globaldefs.tex") }
    func test41KnownKeysValueVariant() throws { try compare("41-known-keys-value-variant.tex") }

    func test42CurrentRegisterConstructors() throws { try compare("42-current-register-constructors.tex") }
    func test43MetaKnownUnknown() throws { try compare("43-meta-known-unknown.tex") }
    func test44BooleanBareTemplate() throws { try compare("44-boolean-bare-template.tex") }
    func test45BooleanBareCurrentSetter() throws { try compare("45-boolean-bare-current-setter.tex") }
    func test46KnownMetaGlobaldefs() throws { try compare("46-known-meta-globaldefs.tex") }
    func test47EqualPropertyMeaningHook() throws { try compare("47-equal-property-meaning-hook.tex") }
    func test48ChoiceContextAcrossList() throws { try compare("48-choice-context-across-list.tex") }
    func test49ChoiceUnknownWithoutValue() throws { try compare("49-choice-unknown-without-value.tex") }
    func test50BooleanDefaultCurrentHelper() throws { try compare("50-boolean-default-current-helper.tex") }

    func test51BooleanDefaultReplacesRequired() throws { try compare("51-boolean-default-replaces-required.tex") }
    func test52MetaKeyCurrentParser() throws { try compare("52-meta-key-current-parser.tex") }

    func test53BooleanDefaultKeyDeletion() throws { try compare("53-boolean-default-key-deletion.tex") }
    func test54BooleanDefaultLocalDeletion() throws { try compare("54-boolean-default-local-deletion.tex") }

    func test55ConstructorContextAcrossDeclarations() throws { try compare("55-constructor-context-across-declarations.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "05-deferred-invalid-real.tex": "Floating-point expressions beyond a finite scalar literal are unsupported",
            "negative-missing-required-key-value.tex": "Invalid value for key",
            "unsupported-code-positive-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "negative-malformed-binding.tex": "Incorrect variable description",
            "negative-missing-binding.tex": "has no implementation",
            "negative-type-mismatch.tex": "do not agree",
            "negative-unknown-code.tex": "has no implementation",
            "negative-unknown-instance.tex": "is unknown"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }

    func testRetainedBoundariesAreExplicit() throws {
        let boundaries = [
            "unsupported-key-property-assignment-hook.tex": "Pending afterassignment is unsupported",
            "unsupported-general-regex.tex": "outside template assignment-token detection",
            "unsupported-regex-assignment-hook.tex": "pending assignment hook",
            "unsupported-known-key-default-value.tex": "Default-valued keys are unsupported by returned-key collection",
            "unsupported-inherited-key-default.tex": "Inherited key defaults are unsupported",
            "unsupported-code-key-declaration-hook.tex": "Pending afterassignment is unsupported for modeled key lists",
            "unsupported-key-list-assignment-hook.tex": "Pending afterassignment is unsupported for modeled key lists",
            "unsupported-key-declaration-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "unsupported-ordinary-keys-globaldefs.tex": "Nonzero globaldefs is unsupported",
            "unsupported-normal-keys-inside-returned-keys.tex": "Ordinary key-list application nested within returned-key collection is unsupported"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains(reason), name + ": " + String(describing: error))
            }
        }
    }
}
