import Foundation
import XCTest
@testable import BarenCore

final class ExplExistUseTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-exist-use")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-EXIST:") },
                           expected.trace, name)
        }
    }

    func testDefinedExpandedName() throws { try compare("defined-expanded-name") }
    func testFollowingArgument() throws { try compare("following-argument") }
    func testAbsentAndRelaxMeanings() throws { try compare("absent-and-relax") }
    func testCurrentLocalAndRestoredDefinitions() throws { try compare("live-redefinition") }
    func testProtectedTargetTokenIsRetained() throws { try compare("protected-target") }
    func testBranchesAreConsumedBeforeTargetArguments() throws { try compare("branch-order") }
    func testEmptyBodyStillConsumesItsArguments() throws { try compare("empty-arguments") }
    func testPortableNameQueryReexpandsOnlyWhenPresent() throws { try compare("name-reexpansion") }
    func testSecondNameExpansionDeterminesTheRelaxTest() throws { try compare("name-relax-second-pass") }
    func testWrapperUsesCurrentBaseButNotReplacedPredicates() throws { try compare("wrapper-redefinition") }
    func testRelaxAliasesAndCurrentStopMeaning() throws { try compare("relax-identities") }
    func testEmptyNameWithoutImplicitCreation() throws { try compare("empty-name") }
    func testNoexpandAndProtectedArgumentsSurviveEdef() throws { try compare("noexpand-and-protection") }
    func testPendingAssignmentCallbackSurvivesQuery() throws { try compare("pending-assignment") }
    func testSavedWrapperRetainsItsMeaning() throws { try compare("saved-wrapper") }
    func testProtectedMacroMayConstructTheName() throws { try compare("protected-name") }

    func testEqualityForms() throws { try compare("equality-forms") }
    func testEqualityMeaning() throws { try compare("equality-meaning") }
    func testEqualityCurrentSetter() throws { try compare("equality-current-setter") }
    func testEqualityAssignmentCallback() throws { try compare("equality-assignment-callback") }
    func testEqualityProtectedWrapper() throws { try compare("equality-protected-wrapper") }
    func testEqualityGlobaldefs() throws { try compare("equality-globaldefs") }

    func testInvalidNamesAndOuterTargetsRemainErrors() throws {
        for (name, reason) in [
            ("undefined-name", "Invalid csname token"),
            ("noexpand-name", "Invalid csname token"),
            ("outer-target", "Forbidden outer control sequence while scanning")
        ] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input("negative/" + name), "probe.cls": ""], engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
                }
            }
        }
    }
}
