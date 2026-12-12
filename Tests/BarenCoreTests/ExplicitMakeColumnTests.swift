import Foundation
import XCTest
@testable import BarenCore

final class ExplicitMakeColumnTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/explicit-make-column")
    }
    private func compile(_ source: String) throws -> PageDocument {
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial], fontProfile: .computerModern)
    }
    private func compare(_ name: String, pages: Int = 1) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0)
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:") }, row.trace, name)
        XCTAssertEqual(document.pages.count, pages, name)
    }
    func testSavedMeaningConsumesRealBox255AndRestoresMaximumDepth() throws { try compare("01-saved-meaning.tex") }
    func testOriginalChildrenSurviveLastboxAndSplit() throws { try compare("02-lastbox-split.tex") }
    func testEachCopiedOutputExecutesItsOwnWrite() throws { try compare("03-copy-write.tex") }
    func testDiscardedOutputNeverExecutesItsWrite() throws { try compare("04-discard-write.tex") }
    func testCurrentTopAndBottomHelpersAreExecuted() throws { try compare("05-live-hooks.tex") }
    func testAssignmentCallbacksObserveActualBoxTransfer() throws { try compare("06-chained-assignment.tex") }
    func testFreeListTransferAndMaximumDepthAssignmentsAreGlobal() throws { try compare("07-global-free-list.tex") }
    func testNaturalRepackingUsesTheOriginalVerticalNodes() throws { try compare("08-natural-repacking.tex") }
    func testBoxHooksAndNestedAftergroupRunInTheOriginalOrder() throws { try compare("09-box-hooks-and-groups.tex") }
    func testMutableDimensionsDoNotChangeThePackedContent() throws { try compare("10-edit-height-depth.tex") }
    func testUnboxedCopiesRetainTheirSeparateDelayedWrites() throws { try compare("11-unbox-copy-write.tex") }
    func testVoidInputStillCreatesARealVerticalOutputBox() throws { try compare("12-void-box-is-real.tex") }
    func testCustomOutputReceivesActualAutomaticallyCutColumnBoxes() throws { try compare("13-custom-output-column.tex", pages: 3) }
    func testOutputEntryCallbackSeesTheBoxBeforeTheKernelConsumesIt() throws { try compare("14-output-entry-assignment.tex", pages: 2) }
    func testSavedCustomColumnCopiesExecuteBothWritesAtPhysicalOutput() throws { try compare("15-custom-output-copy-write.tex", pages: 2) }
    func testCustomOutputCanDiscardTheColumnAndItsWrite() throws { try compare("16-custom-output-discard-write.tex", pages: 2) }
    func testOutputGroupDiscardsItsOwnAftergroupButRunsTheInnerGroup() throws { try compare("17-custom-output-aftergroup.tex", pages: 2) }
    func testAssignmentCallbackCanClearAnEarlierEnlargedPageInsertion() throws { try compare("18-cleared-insertion.tex") }
    func testOnlyAVerticalEnlargedPageInsertionSelectsTheSpecialColumnPath() throws { try compare("19-horizontal-insertion.tex") }
    func testDirectOuterHBoxesReachTheActualCustomColumn() throws { try compare("20-direct-outer-hboxes.tex", pages: 3) }
    func testDirectCopiedAndConsumedHorizontalAndVerticalRegistersKeepTheirDimensions() throws { try compare("21-direct-register-boxes.tex", pages: 3) }
    func testDirectBoxesUseCurrentInterlineGlueAndPreviousDepth() throws { try compare("22-direct-interline-glue.tex", pages: 2) }
    func testEachDirectRegisterCopyAndEachColumnCopyOwnsItsWrite() throws { try compare("23-direct-copy-writes.tex", pages: 2) }
    func testDirectBoxContentsRunBeforeThePendingPageBuilder() throws { try compare("24-direct-box-trigger-order.tex", pages: 3) }
    func testAnOuterRuleSuppressesInterlineGlueBeforeTheFollowingBox() throws { try compare("25-direct-rule-depth.tex", pages: 2) }
    func testDirectBoxAftergroupRunsAfterPageBuildingAndDepthSurvivesItsGroup() throws { try compare("26-direct-box-group-order.tex", pages: 3) }
    func testDirectVerticalBoxDimensionEditsKeepTheOriginalContentOffset() throws { try compare("27-direct-vbox-height-edit.tex", pages: 2) }
    func testRestoredStandardOutputReceivesThePendingBoxes() throws { try compare("28-restore-pending-boxes.tex") }
    func testRestoredStandardOutputOwnsThePendingBoxWrites() throws { try compare("29-restore-pending-writes.tex") }
    func testRestoredStandardOutputKeepsTheProcessedGlueAndPenalty() throws { try compare("30-restore-pending-glue.tex") }
    func testRestoringAfterATopskipChangeKeepsTheCapturedFirstBaseline() throws { try compare("31-restore-changed-topskip.tex") }
    func testRestoringWithTrailingGlueKeepsThatContribution() throws { try compare("32-restore-unprocessed-glue.tex") }
    func testRestoringAfterVsizeChangesKeepsTheCapturedPageGoal() throws { try compare("33-restore-changed-goal.tex") }
    func testRestoringAfterMaxdepthChangesKeepsTheCapturedPageDepthLimit() throws { try compare("34-restore-changed-maxdepth.tex") }
    func testRestoringKeepsTheMarkBeforeTheFirstBox() throws { try compare("35-restore-leading-mark.tex", pages: 2) }
    func testRestoringWithAnOversizedTrailingGlueDefersItsPageBreak() throws { try compare("36-restore-overflowing-glue.tex", pages: 2) }
    func testRestoringWithATallFirstBoxWaitsForABreakpoint() throws { try compare("37-restore-tall-first-box.tex", pages: 2) }
    func testAWriteBeforeTheFirstBoxSurvivesTheOutputSwitch() throws { try compare("38-restore-leading-write.tex") }
    func testCurrentCombineHelperCanRunOnNativeMaterial() throws { try compare("negative/native-combine-wrapper.tex") }
    func testExplicitColumnBoxCanShipAtTheBackendOrigin() throws { try compare("negative/explicit-primitive-shipout.tex", pages: 3) }
    func testDirectlyContributedColumnCanShipAtTheBackendOrigin() throws { try compare("negative/direct-primitive-shipout.tex", pages: 3) }

    func testFootnoteRegisterIsUnboxedUnderTheCurrentSeparator() throws {
        try compare("negative/footnotes.tex")
        let source = try String(contentsOf: fixtures.appendingPathComponent("negative/footnotes.tex"), encoding: .utf8)
        let run = source.replacingOccurrences(of: #"\@makecol\box\@outputbox"#, with: #"""
        \def\footnoterule{\typeout{COL:rule}\hrule width20pt height1pt}
        \@makecol
        \typeout{COL:consumed=\ifvoid\footins yes\else no\fi/\ifvoid255 yes\else no\fi}
        \copy\@outputbox\box\@outputbox
        """#)
        let doc = try compile(run)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("COL:") }, ["COL:rule", "COL:consumed=yes/yes"])
        let lines = doc.pages.flatMap(\.rules).filter { $0.heightSP == 65536 }
        XCTAssertEqual(lines.map(\.widthSP), [20 * 65536, 20 * 65536])
        XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.text == "F" }.count, 2)
    }

    func testHorizontalFootnoteRegisterCannotBeUnboxedVertically() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("negative/footnotes.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(source.replacingOccurrences(
            of: #"\setbox\footins=\vbox"#, with: #"\setbox\footins=\hbox"#))) { error in
            XCTAssertTrue(String(describing: error).contains("Cannot unbox a horizontal"), String(describing: error))
        }
    }

    func testExplicitTopAndBottomQueuesMatchFrozenInputs() throws {
        try compare("negative/top-float.tex")
        try compare("negative/bottom-float.tex")
    }

    func testExplicitFloatQueuesConsumeInListOrderAndKeepRulesAndDelayedWrites() throws {
        let source = #"""
        \documentclass{article}
        \pagestyle{empty}\makeatletter
        \begin{document}
        \begingroup
        \@colht=105pt\let\@texttop\relax\let\@textbottom\relax
        \let\backup\@makecol
        \def\@toplist{}\def\@botlist{}
        \setbox255=\vbox{\hbox{Ag}\write16{FL=Body/\thepage}}
        \setbox\bx@A=\vbox{\hbox{F1}\write16{FL=F1/\thepage}}
        \setbox\bx@B=\vbox{\hbox{F2}\write16{FL=F2/\thepage}}
        \setbox\bx@C=\vbox{\hbox{F3}\write16{FL=F3/\thepage}}
        \def\@toplist{\@elt\bx@C\@elt\bx@A}\def\@botlist{\@elt\bx@B}
        \def\@freelist{}
        \def\topfigrule{\hrule width20pt height1pt\write16{FL=trule}}\def\botfigrule{\hrule width12pt height2pt\write16{FL=brule}}
        \backup
        \def\@elt#1{\typeout{QUE=\number#1/\ifvoid#1v\else t\fi}}\@freelist\let\@elt\relax
        \typeout{END=\ifx\@toplist\@empty T\fi/\ifx\@botlist\@empty B\fi/\number\wd\@outputbox/\number\ht\@outputbox/\number\dp\@outputbox}
        \box\@outputbox
        \endgroup
        \noindent X\end{document}
        """#
        let doc = try compile(source)
        let events = doc.messages.filter {
            $0.hasPrefix("QUE=") || $0.hasPrefix("END=") || $0.hasPrefix("FL=")
        }
        XCTAssertEqual(events, [
            "QUE=250/v", "QUE=252/v", "QUE=251/v", "END=T/B/1310720/6881280/0",
            "FL=F3/1", "FL=F1/1", "FL=trule", "FL=Body/1", "FL=brule", "FL=F2/1"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.rules).map(\.widthSP), [20 * 65536, 12 * 65536])
    }

    func testUnrepresentedColumnMaterialRemainsAnExplicitBoundary() throws {
        for (name, reason) in [
            ("enlarged-page", "An enlarged-page insertion"),
            ("enlarged-afterassignment", "An enlarged-page insertion"),
            ("enlarged-live-combine", "An enlarged-page insertion")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try compile(source), name) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
    }
}
