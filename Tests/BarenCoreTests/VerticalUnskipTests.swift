import Foundation
import XCTest
@testable import BarenCore

final class VerticalUnskipTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/vertical-unskip")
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
                files: ["main.tex": input(name), "probe.cls": #"\fontsize{10}{12}\selectfont"#],
                fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("UNSKIP:") }, expected.trace, name)
        }
    }

    func test01PreambleEmpty() throws { try compare("01-preamble-empty.tex") }
    func test02DocumentEmpty() throws { try compare("02-document-empty.tex") }
    func test03AfterParagraph() throws { try compare("03-after-paragraph.tex") }
    func test06AfterPenalty() throws { try compare("06-after-penalty.tex") }
    func test07AfterKern() throws { try compare("07-after-kern.tex") }
    func test09PreambleAssignmentCallback() throws { try compare("09-preamble-assignment-callback.tex") }
    func test10SavedAlias() throws { try compare("10-saved-alias.tex") }
    func test11InternalVerticalGlue() throws { try compare("11-internal-vertical-glue.tex") }
    func test12PageReset() throws { try compare("12-page-reset.tex") }
    func test13AfterRule() throws { try compare("13-after-rule.tex") }
    func test14AfterMark() throws { try compare("14-after-mark.tex") }
    func test15AfterWrite() throws { try compare("15-after-write.tex") }
    func test18EmptyInternalVbox() throws { try compare("18-empty-internal-vbox.tex") }
    func test19NestedGroupNoopKeepsVerticalState() throws { try compare("19-nested-group-noop-keeps-vertical-state.tex") }
    func test20HorizontalAndInternalVerticalSeparation() throws { try compare("20-horizontal-and-internal-vertical-separation.tex") }
    func test21QuickLengthWrapper() throws { try compare("21-quick-length-wrapper.tex") }
    func test22EmptyVerticalBeforePageLimit() throws { try compare("22-empty-vertical-before-page-limit.tex") }

    func test23CopiedBoxKeepsInternalGlue() throws { try compare("23-copied-box-keeps-internal-glue.tex") }
    func test24UnboxPenaltyTailAndSourceOwnership() throws { try compare("24-unbox-penalty-tail-and-source-ownership.tex") }
    func test25InternalCopyRemovesOnlyCopiedGlue() throws { try compare("25-internal-copy-removes-only-copied-glue.tex") }
    func test26InternalUnboxWhatsitBlocksRemoval() throws { try compare("26-internal-unbox-whatsit-blocks-removal.tex") }
    func test34EmptyParagraphThenBoxParagraphAndPage() throws { try compare("34-empty-paragraph-then-box-paragraph-and-page.tex") }
    func test35EmptyParagraphThenNonglueNodes() throws { try compare("35-empty-paragraph-then-nonglue-nodes.tex") }

    func test36EmptyParagraphThenNewpage() throws { try compare("36-empty-paragraph-then-newpage.tex") }
    func test37EmptyParagraphThenClearpage() throws { try compare("37-empty-paragraph-then-clearpage.tex") }
    func test38TopZeroGlueThenNewpage() throws { try compare("38-top-zero-glue-then-newpage.tex") }
    func test39TopZeroGlueThenClearpage() throws { try compare("39-top-zero-glue-then-clearpage.tex") }

    func testObservedVerticalGlueKeepsTheExplicitRemovalBoundary() throws {
        for name in ["04-after-zero-glue.tex", "05-after-positive-glue.tex", "08-initial-glue.tex",
                     "16-initial-zero-glue.tex", "17-retained-stretch-glue.tex",
                     "27-outer-unvcopy-glue-boundary.tex", "29-rejected-page-owned-glue.tex",
                     "30-rejected-discarded-page-glue.tex", "31-rejected-empty-paragraph-after-body.tex",
                     "32-rejected-initial-empty-paragraph.tex", "33-rejected-zero-parskip-recorded-in-vertical-mode.tex"] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue(String(describing: error).contains("Removing vertical glue with unskip is unsupported"),
                              name + ": " + String(describing: error))
            }
        }
    }

    func testOutputWrapperRetainsItsExistingBoundary() throws {
        let source = try input("28-output-wrapper-empty-vertical-list.tex")
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                             fontProfile: .computerModern)) { error in
            XCTAssertTrue(String(describing: error).contains("Layout or delayed I/O in standard output page actions is unsupported"),
                          String(describing: error))
        }
    }
}
