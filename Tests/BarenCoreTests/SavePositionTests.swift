import Foundation
import XCTest
@testable import BarenCore

final class SavePositionTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String]; let tracePrefix: String? }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/save-positions")
    }
    private func compile(_ source: String, engine: BarenEngineProfile = .standard,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        // Unit tests provide the relevant article defaults. The independent
        // verifier executes each unchanged input with the original article.cls.
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \def\footnotesize{\@setfontsize\footnotesize{8}{9.5}}
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \floatsep=12pt plus2pt minus2pt\textfloatsep=20pt plus2pt minus4pt
        \intextsep=12pt plus2pt minus2pt
        \@fptop=0pt plus1fil\@fpsep=8pt plus2fil\@fpbot=0pt plus1fil
        \footnotesep=6.65pt\skip\footins=9pt plus4pt minus2pt
        \def\footnoterule{\kern-3pt\hrule width.4\columnwidth\kern2.6pt}
        \long\def\@makefntext#1{\parindent1em\noindent\hbox to1.8em{\hss\@makefnmark}#1}
        \abovedisplayskip=10pt plus2pt minus5pt\abovedisplayshortskip=0pt plus3pt
        \belowdisplayskip=10pt plus2pt minus5pt\belowdisplayshortskip=6pt plus3pt minus3pt
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \onecolumn\raggedbottom\pagestyle{plain}
        """#
        let input = source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\documentclass[twocolumn]{article}"#,
                                  with: #"\documentclass{probe}\textwidth=469pt\oddsidemargin=0pt\evensidemargin=0pt\parindent=10pt\twocolumn\flushbottom"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: engine,
                                        readerLayout: reader).document
    }
    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
    }
    @discardableResult
    private func compare(_ name: String) throws -> PageDocument {
        let expected = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let reference = try XCTUnwrap(expected.cases[name + ".tex"])
        let trace = reference.trace
        var last: PageDocument?
        for engine in [BarenEngineProfile.standard, .dvi] {
            let document = try compile(source(name), engine: engine)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix(reference.tracePrefix ?? "BAREN-POS:") }, trace, name + "/" + engine.rawValue)
            XCTAssertTrue(document.pages.allSatisfy { $0.rules.allSatisfy { $0.deferredIO == nil } })
            last = document
        }
        return try XCTUnwrap(last)
    }
    func testSavedPositionsFollowExpansionAndBothProtrudingEdges() throws {
        let input = #"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \hsize=22pt \parfillskip=0pt \spaceskip=3pt plus 10pt minus 2pt \parindent=0pt
        \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
        \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2
        \def\observe{\pdfsavepos\write16{PFX:\number\pdflastxpos/\number\pdflastypos}}
        \noindent\observe A\observe\space B.\observe\space A\observe\space B.\observe\par
        \noindent X Z.\par\end{document}
        """#
        // latex and pdflatex agree before the first character, after the
        // expanded A, and after the period on each of the two lines.
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compile(input, engine: engine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:8717598/46515936", "PFX:9218949/46515936", "PFX:10372382/46515936",
                "PFX:9218949/45729504", "PFX:10372382/45729504"
            ])
            let next = input.replacingOccurrences(of: #"\observe\space A"#, with: #"\observe\space\observe A"#)
            let marked = try compile(next, engine: engine)
            XCTAssertEqual(marked.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:8717598/46515936", "PFX:9218949/46515936", "PFX:10372382/46515936",
                "PFX:8717598/45729504", "PFX:9218949/45729504", "PFX:10372382/45729504"
            ])
            XCTAssertEqual(marked.pages.flatMap(\.runs).map(\.xSP), doc.pages.flatMap(\.runs).map(\.xSP))
            for page in marked.pages + doc.pages {
                XCTAssertTrue(page.rules.allSatisfy { $0.deferredIO == nil })
            }
        }
    }

    func testPositionChangesOnlyAtPhysicalShipout() throws { try compare("basic") }
    func testEachBoxCopyKeepsItsOwnPhysicalPosition() throws { try compare("copied-boxes") }
    func testTwoColumnsShipTogetherInListOrder() throws { try compare("columns") }
    func testBottomFloatUsesItsFinalPlacement() throws { try compare("float") }
    func testDiscardedLeaderGlueDoesNotSaveOrWrite() throws { try compare("leaders") }
    func testMathKeepsTheActualInnerPosition() throws { try compare("math") }
    func testPageHeightAndOffsetsAreReadAtShipout() throws { try compare("media") }
    func testImmediatePrefixDoesNotForceASavedPosition() throws { try compare("immediate-prefix") }
    func testUnusedStoredBoxDoesNotChangeCoordinates() throws { try compare("no-shipout") }
    func testAliasesIntegerScansAndGroupLifetime() throws { try compare("aliases-group") }
    func testHeightChangesBetweenColumnsApplyToBoth() throws { try compare("columns-height") }
    func testCopiesAndUnboxingRetainNestedMathPositions() throws { try compare("copied-math") }
    func testFootnotePositionsUseTheFinalInsertionLocation() throws { try compare("footnote") }
    func testPositionsDoNotChangeMathSpacingOrScriptPlacement() throws { try compare("inline-math-spacing") }
    func testDiscardedLeaderGlueDoesNotSaveNestedMathPositions() throws { try compare("leader-math") }
    func testOnlyTheChosenMathStyleContributesPositions() throws { try compare("math-choice") }
    func testFinalPageHeightIsReadAfterThePositionWasScanned() throws { try compare("shipout-height") }
    func testVerticalListPositionIncludesOnlyPrecedingGlue() throws { try compare("vertical-list") }
    func testVerticalPositionIncludesBoxDepth() throws { try compare("vertical-depth") }
    func testVerticalPositionUsesItsOwnGlueStretchPrefix() throws { try compare("vertical-stretch") }
    func testVerticalNodesFollowTheirSelectedPhysicalPage() throws { try compare("vertical-breaks") }
    func testCarriedVerticalNodesPrecedeTheNewPagesTopSkip() throws { try compare("vertical-tail-at-break") }
    func testOnlyCarriedVerticalNodesDoNotCreateAPageAtClearpage() throws {
        XCTAssertEqual(try compare("vertical-tail-at-break-only-markers").pages.count, 1)
    }
    func testOnlyCarriedVerticalNodesDoNotCreateAPageAtDocumentEnd() throws {
        XCTAssertEqual(try compare("vertical-tail-at-break-only-markers-end").pages.count, 1)
    }
    func testParagraphTailLeadersAreDiscardedAfterDestructiveBoxSelection() throws { try compare("leader-forms") }
    func testVisibleLeadersSaveEveryPositionButSuppressTheirWrites() throws { try compare("leaders-visible") }
    func testRepeatedLeaderNodesCanBeCopiedIntoTextAndMathBoxes() throws { try compare("leaders-copied-box") }
    func testRepeatedLeaderNodesCanBeCopiedIntoFootnotes() throws { try compare("leaders-footnote") }
    func testUnboxingLeadersRemapsTheirNestedPositions() throws { try compare("leaders-unboxed") }
    func testUnboxingCanMakeAPreviouslyUnpaintedLeaderVisible() throws { try compare("leader-realign-after-unbox") }
    func testRealignedLeaderMaterialCanBeStoredAndCopiedAgain() throws { try compare("leader-realign-in-copied-hbox") }
    func testUnboxingCanRealignLeadersAtParagraphStart() throws { try compare("leader-unbox-visible-at-paragraph-start") }
    func testAHorizontalPositionNodeCreatesAnEmptyLine() throws { try compare("only-horizontal-node") }
    func testOnlyVerticalPositionNodesDoNotShipAPage() throws { try compare("only-vertical-node") }
    func testAZeroSizeSavedBoxRetainsItsPositionNode() throws { try compare("save-only-box") }
    func testAFormulaContainingOnlyPositionNodesHasNoInk() throws { try compare("save-only-math") }
    func testDirectInternalVerticalListPositionRetainsItsOriginalLocation() throws {
        try compare("whatsits-internal-vertical-box")
    }
    func testTextLigatureAndKernBoundariesRemainUnchanged() throws { try compare("inline-text-boundaries") }
    func testWritesObserveOnlyEarlierSaveNodesInListOrder() throws { try compare("write-order") }
    func testGlobalPrefixIsRejectedLikeTheOriginal() throws {
        XCTAssertThrowsError(try compile(source("negative-global-prefix"))) {
            XCTAssertTrue(String(describing: $0).contains("Invalid assignment after global prefix"), String(describing: $0))
        }
    }
    func testRunningHeadPositionsRemainAnExplicitUnsupportedBoundary() throws {
        XCTAssertThrowsError(try compile(source("unsupported-headings-positions"))) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported running head template"), String(describing: $0))
        }
    }
    func testPhysicalMagnificationRemainsAnExplicitRendererBoundary() throws {
        XCTAssertThrowsError(try compile(source("unsupported-magnification"))) {
            XCTAssertTrue(String(describing: $0).contains("Non-default physical page magnification"), String(describing: $0))
        }
    }
    func testAutomaticPageHeightIsAnExplicitUnsupportedBoundary() throws {
        XCTAssertThrowsError(try compile(source("media-zero"))) {
            XCTAssertTrue(String(describing: $0).contains("automatic page height"), String(describing: $0))
        }
    }
    func testSeparateJobsStartAtZero() throws {
        try compare("basic")
        try compare("no-shipout")
    }
    func testReaderPositionsMatchThePhysicalGlyphCoordinates() throws {
        let text = #"\documentclass{article}\pagestyle{empty}\begin{document}\noindent\pdfsavepos\write16{BAREN-POS:X:\the\pdflastxpos,\the\pdflastypos}X\end{document}"#
        for scale in [80, 100, 137, 200] {
            let frame = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                        marginsMM: .init(top: 15.23, right: 11.17, bottom: 18.41, left: 23.37),
                                        textScalePercent: scale)
            let document = try compile(text, reader: frame)
            let page = try XCTUnwrap(document.pages.first)
            let glyph = try XCTUnwrap(page.runs.first { $0.text == "X" })
            XCTAssertTrue(document.messages.contains("BAREN-POS:X:\(glyph.xSP),\(page.heightSP - glyph.ySP)"),
                          "scale \(scale): \(document.messages)")
        }
    }
}
