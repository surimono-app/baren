import Foundation
import XCTest
@testable import BarenCore

final class ObeySpacesTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/obey-spaces")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compile(_ name: String, profile: BarenEngineProfile) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": input(name),
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern, engineProfile: profile)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let frozen = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(frozen.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try compile(name, profile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("BAREN-OBS:") }, frozen.trace, name)
        }
    }

    func testOriginalFormatMeanings() throws { try compare("format-meanings.tex") }
    func testInitialActiveSpaceCopiesTheFormatSpace() throws { try compare("initial-active-space.tex") }
    func testLaterSpaceRedefinitionDoesNotChangeObeyedSpace() throws { try compare("space-redefinition.tex") }
    func testActiveSpaceCopiesCurrentHelperMeaning() throws { try compare("current-obeyed-copy.tex") }
    func testSavedMeaningAndSavedActiveTokenRemainDistinct() throws { try compare("saved-meaning-and-token.tex") }
    func testRepeatedCallCopiesNewHelperMeaning() throws { try compare("reapply-current-helper.tex") }
    func testNestedGroupsRestoreCategoryAndMeaning() throws { try compare("nested-scope.tex") }
    func testPositiveGlobaldefsPreservesBothAssignments() throws { try compare("globaldefs-positive.tex") }
    func testNegativeGlobaldefsOverridesExplicitGlobal() throws { try compare("globaldefs-negative.tex") }
    func testGlobalPrefixAppliesToFirstAssignmentOnly() throws { try compare("global-prefix-first-assignment.tex") }
    func testAfterassignmentCanChangeTheMeaningBeforeCopy() throws { try compare("afterassignment-current-helper.tex") }
    func testAfterassignmentSeesTheOriginalNextLetToken() throws { try compare("afterassignment-next-token.tex") }
    func testSavedPublicAliasSurvivesPublicReplacement() throws { try compare("saved-public-alias.tex") }
    func testSavedPublicAliasUsesCurrentHiddenCommand() throws { try compare("current-hidden-meaning.tex") }
    func testProtectedExpansionRetainsRobustCommand() throws { try compare("protected-expansion.tex") }
    func testOrdinaryEdefExpandsOriginalBody() throws { try compare("edef-meaning.tex") }
    func testExistingTokensKeepTheirOriginalCategories() throws { try compare("pretokenized-and-late-input.tex") }
    func testMultipleHorizontalSpacesRetainTheirWidths() throws { try compare("multiple-spaces-hbox.tex") }
    func testLeadingVerticalSpacesAreIgnored() throws { try compare("leading-vertical-spaces.tex") }
    func testControlWordDoesNotDiscardActiveSpaces() throws { try compare("control-word-spaces.tex") }
    func testLineEndCommentAndTabRetainTheirSeparateRules() throws { try compare("lines-comments-tabs.tex") }
    func testObeyedSpacesRemainBreakable() throws { try compare("breakable-paragraph.tex") }
    func testOrdinaryAndVerbatimSpacesKeepDifferentSpaceFactors() throws { try compare("sentence-space-factor.tex") }
    func testCharacterMeaningCopiesWithoutExpansion() throws { try compare("character-meaning-copy.tex") }
    func testTabuSpaceCapturePatternRetainsMeaningAndToken() throws { try compare("tabu-saved-space-pattern.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for (name, reason) in [
            "negative/undefined-helper.tex": "Undefined control sequence",
            "negative/long-prefix.tex": "Expected a macro definition"
        ] {
            XCTAssertNotEqual(try XCTUnwrap(reference.cases[name]).exit, 0)
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try compile(name, profile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
                }
            }
        }
    }

    func testGlobalActiveMeaningDoesNotLeakToAnotherJob() throws {
        _ = try TeXEngine.evaluate(entry: "first.tex", files: ["first.tex":
            #"\def\obeyedspace{G}\globaldefs=1\obeyspaces\globaldefs=0\catcode32=10\relax X\bye"#])
        try compare("initial-active-space.tex")
    }
}
