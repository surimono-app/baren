import Foundation
import XCTest
@testable import BarenCore

final class LastNodeTypeTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/last-node-type")
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }
    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let output = try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source(name),
                // The original article loader finishes with an empty
                // clearpage. Keep its observable outer-list penalty.
                "probe.cls": #"""
                \fontsize{10}{12}\selectfont
                \textwidth=345pt\columnwidth=\textwidth\linewidth=\textwidth\hsize=\textwidth
                \def\footnotesize{\@setfontsize\footnotesize{8}{9.5}}
                \footnotesep=6.65pt\skip\footins=9pt plus4pt minus2pt
                \def\footnoterule{\kern-3pt\hrule width.4\columnwidth\kern2.6pt}
                \long\def\@makefntext#1{\parindent1em\noindent\hbox to1.8em{\hss\@makefnmark}#1}
                \clearpage
                """#,
            ], fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("NODE:") }, expected.trace, name)
        }
    }

    func testInternalTypes() throws { try compare("01-internal-types.tex") }
    func testCopyConsumeAndRemoval() throws { try compare("02-internal-copy-consume.tex") }
    func testEmptyAndDetachedBoxes() throws { try compare("03-internal-lastbox.tex") }
    func testGroupAndDepthDoNotChangeNodeIdentity() throws { try compare("04-internal-group.tex") }
    func testOuterTypes() throws { try compare("05-outer-types.tex") }
    func testDiscardedTopNodesRemainObservable() throws { try compare("06-discarded-top-nodes.tex") }
    func testEmptyParagraphs() throws { try compare("07-empty-paragraphs.tex") }
    func testPageTransitions() throws { try compare("08-page-transitions.tex") }
    func testWritesAndMarksHaveDifferentTypes() throws { try compare("09-whatsits.tex") }
    func testBuildingABoxDoesNotAppendIt() throws { try compare("10-box-construction.tex") }
    func testPreviousDepthIsNotANode() throws { try compare("11-depth-and-removal.tex") }
    func testSavedAliasPrimitiveIdentityAndExpression() throws { try compare("12-alias-and-expression.tex") }
    func testWriteExpansionUsesAnEmptyList() throws { try compare("13-write-expansion.tex") }
    func testOuterUnboxingExposesOriginalTail() throws { try compare("14-outer-unbox.tex") }
    func testVerticalBoxKindSurvivesDimensionEdits() throws { try compare("15-outer-vtop-and-shift.tex") }
    func testPreambleQuery() throws { try compare("16-preamble-query.tex") }
    func testParagraphMarksFollowTheirActualLine() throws { try compare("21-paragraph-marks.tex") }
    func testOrdinaryWhatsitsStayInsideTheParagraphBox() throws { try compare("22-paragraph-whatsits.tex") }
    func testFootnoteInsertionAndFollowingParagraphTail() throws { try compare("23-footnote-tails.tex") }
    func testMarksAndInsertionsKeepTheirMigrationOrder() throws { try compare("24-migrated-node-order.tex") }
    func testEmptyParagraphMarkSurvivesDepthAndGroups() throws { try compare("25-empty-paragraph-mark.tex") }
    func testLeadingInsertionIsReplacedByFollowingBox() throws { try compare("26-leading-footnote.tex") }

    func testUnmodeledHorizontalAndMathListsAreDiagnosed() throws {
        for (name, reason) in [
            ("17-boundary-horizontal.tex", "Lastnodetype in horizontal or unmodeled vertical material"),
            ("18-boundary-hbox.tex", "Lastnodetype in horizontal mode"),
            ("19-boundary-math.tex", "Lastnodetype in math mode"),
        ] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source(name), "probe.cls": ""], fontProfile: .computerModern)) { error in
                XCTAssertTrue(String(describing: error).contains(reason), String(describing: error))
            }
        }
    }

    func testCustomOutputBuilderQueryIsDiagnosedBeforePageOutput() throws {
        for profile in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: [
                "main.tex": source("20-boundary-custom-output.tex"),
                "probe.cls": "",
            ], fontProfile: .computerModern, engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains(
                    "Lastnodetype in the custom output page builder is unsupported"),
                    String(describing: error))
            }
        }
    }
}
