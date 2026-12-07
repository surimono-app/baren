import Foundation
import XCTest
@testable import BarenCore

final class ExplSkipInitializationTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-skip-initialization")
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
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("SKIP:") }, expected.trace, name)
        }
    }

    func testReservedRegistersAndOriginalHelperMeanings() throws { try compare("01-reserved-meanings.tex") }
    func testCreateOrClearForNamesAndDirectTokens() throws { try compare("02-create-and-clear.tex") }
    func testLocalGlobalAssignmentAndGloballyConstructedNames() throws { try compare("03-scope-and-global-names.tex") }
    func testGlobaldefsControlsAssignmentsAndConstruction() throws { try compare("04-globaldefs.tex") }
    func testTheCurrentExistencePredicateSelectsTheBranch() throws { try compare("05-current-existence-predicate.tex") }
    func testSavedWrappersUseTheCurrentZeroHelpers() throws { try compare("06-current-zero-and-saved-wrapper.tex") }
    func testNewRegistersRetainTheirExistingNumberedValues() throws { try compare("07-current-constructor-and-prefilled-register.tex") }
    func testNamedWrapperExpandsTheNameAndCallsTheCurrentBase() throws { try compare("08-named-current-base.tex") }
    func testAssignmentCallbacksRetainTheFollowingToken() throws { try compare("09-assignment-callback-order.tex") }
    func testGlueZeroingSavesTheDimensionHelperMeaning() throws { try compare("10-zero-dimension-alias.tex") }
    func testZeroRegisterRemainsAnOrdinaryMutableGlueRegister() throws { try compare("11-mutable-zero-register.tex") }
    func testNameAndValueVariantsRetainGlueComponents() throws { try compare("12-name-and-value-variants.tex") }
    func testCurrentSetterAndSavedGlueExpressionPrimitive() throws { try compare("13-current-setter-and-saved-primitive.tex") }
    func testRelaxNamesAndSavedExistencePredicate() throws { try compare("14-relax-name-and-predicate-alias.tex") }

    func testOriginalRejectedInputsDoNotExecuteLaterCode() throws {
        for name in ["15-invalid-named-target.tex", "16-rejected-forced-duplicate.tex", "17-rejected-undefined-value.tex"] {
            let expected = try reference(name)
            XCTAssertNotEqual(expected.exit, 0, name)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let report = try TeXEngine.inspect(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile) { _ in .stop }
                XCTAssertNotEqual(report.status, .completed, name)
                XCTAssertFalse(report.diagnostics.isEmpty, name)
                XCTAssertEqual(report.messages.filter { $0.hasPrefix("SKIP:") }, expected.trace, name)
            }
        }
    }

    func testReservedGlueValuesAreIsolatedAcrossJobs() throws {
        _ = try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{probe}\ExplSyntaxOn\global\c_zero_skip=4pt plus 2fil\relax\global\l_tmpa_skip=9pt\relax\ExplSyntaxOff\begin{document}X\end{document}"#,
            "probe.cls": ""
        ])
        try compare("01-reserved-meanings.tex")
    }
}
