import Foundation
import XCTest
@testable import BarenCore

final class ExplIntegerInlineTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-integer-inline")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-STEP:") },
                           expected.trace, name)
        }
    }

    func testAllFormsPositiveNegativeAndEmptyRanges() throws { try compare("forms.tex") }
    func testNestedLoopsShareTheMappingCounter() throws { try compare("nested.tex") }
    func testCallbackAssignmentsDoNotChangeFrozenBounds() throws { try compare("frozen-bounds.tex") }
    func testProtectedWrapperSurvivesExpandedDefinitions() throws { try compare("protected-edef.tex") }
    func testSavedShortWrapperUsesTheCurrentFullWrapper() throws { try compare("saved-current-wrapper.tex") }
    func testFirstCounterAssignmentRunsThePendingHook() throws { try compare("assignment-callback.tex") }
    func testAssignmentHookChangesBoundsBeforeTheyAreEvaluated() throws { try compare("assignment-changes-bounds.tex") }
    func testOrdinaryBreakRestoresTheCounter() throws { try compare("break-cleanup.tex") }
    func testNestedBreakOnlyLeavesTheInnerLoop() throws { try compare("nested-break.tex") }
    func testMappingBreakRunsCleanupBeforeItsResult() throws { try compare("mapping-break.tex") }
    func testLocalCallbackAssignmentsKeepTheSurroundingGroup() throws { try compare("local-state.tex") }
    func testGeneratedCallbackUsesTheCurrentGlobalSetter() throws { try compare("current-setter.tex") }
    func testIterationAndCleanupUseTheCurrentHelpers() throws { try compare("current-function-and-cleanup.tex") }
    func testGeneratedCallbackSurvivesTheSurroundingGroup() throws { try compare("global-callback.tex") }
    func testGlobalAssignmentsRespectNegativeGlobaldefs() throws { try compare("negative-globaldefs.tex") }
    func testPositiveGlobaldefsPreservesCallbackAssignments() throws { try compare("positive-globaldefs.tex") }
    func testLaterIterationsUseTheCurrentCallback() throws { try compare("current-callback.tex") }
    func testMappingCounterRetainsItsNumberedRegisterAndGlobalAssignmentEffects() throws { try compare("counter-alias.tex") }
    func testEmptyRangeStillAssignsAndRetainsItsCallback() throws { try compare("empty-range-lifecycle.tex") }
    func testCallbackProducesRealBoxesAndRules() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("body-layout.tex"), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "A1BA2BA3BA4B")
            XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.widthSP),
                           [4, 3, 2, 1].map { $0 * 65_536 })
            XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.heightSP),
                           Array(repeating: 2 * 65_536, count: 4))
        }
    }

    func testOriginalRejectedInputsRemainExplicitErrors() throws {
        let reasons = [
            "negative/zero-step.tex": "Integer step cannot be zero",
            "negative/overflow.tex": "Integer expression arithmetic overflow",
            "negative/undefined-bound.tex": "Undefined control sequence",
            "negative/invalid-callback-parameter.tex": "Undefined parameter in macro definition"
        ]
        for (name, reason) in reasons.sorted(by: { $0.key < $1.key }) {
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
