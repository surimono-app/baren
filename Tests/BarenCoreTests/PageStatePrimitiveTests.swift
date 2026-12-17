import Foundation
import XCTest
@testable import BarenCore

final class PageStatePrimitiveTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/page-state-primitives")
    }
    private let articleDefaults = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#

    private func compile(_ name: String, engine: BarenEngineProfile = .standard) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        return try compileSource(source, engine: engine)
    }

    private func compileSource(_ source: String, engine: BarenEngineProfile = .standard) throws -> PageDocument {
        let twoColumns = source.contains(#"\documentclass[twocolumn]{article}"#)
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass[twocolumn]{article}"#, with: #"\documentclass{probe}"#)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": articleDefaults + (twoColumns ? "\n\\twocolumn" : "")
        ], fontProfile: .computerModern, engineProfile: engine).document
    }

    @discardableResult private func compare(_ name: String) throws -> PageDocument {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        var result: PageDocument?
        for engine in [BarenEngineProfile.standard, .dvi] {
            let document = try compile(name, engine: engine)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-SHRINK:") || $0.hasPrefix("BAREN-GOAL:") },
                           expected.trace, name + "/" + engine.rawValue)
            XCTAssertNoThrow(try document.classicDVI())
            result = document
        }
        return try XCTUnwrap(result)
    }

    func testPageRegistersIncludeDisplayTailBeforeTheNextToken() throws {
        // latex and pdflatex, 10pt article. These are sp, read immediately
        // after the display, at \par and again after the page builder runs.
        let examples = [
            (#"\[2+3\]"#, "3134805/655360"),
            (#"\noindent T$$2+3$$"#, "2807125/196608"),
            (#"\noindent T$$2+3\eqno(1)$$"#, "2916352/196608"),
            (#"\noindent T$$\halign{#\cr A\cr B\cr}$$"#, "4456448/655360")
        ]
        for (display, expected) in examples {
            let source = #"""
            \documentclass{article}\pagestyle{empty}
            \abovedisplayskip=10pt plus2pt minus5pt
            \abovedisplayshortskip=0pt plus3pt
            \belowdisplayshortskip=6pt plus3pt minus3pt
            \belowdisplayskip=\abovedisplayskip
            \def\spot#1{\typeout{PFX:#1-\number\pagetotal/\number\pageshrink}}
            \begin{document}
            \noindent\vrule width6pt height10pt depth3pt\par
            \kern5pt\kern-3pt\relax\par\spot{a}
            \#(display)\spot{d}\par\spot{b}\penalty10000\spot{c}
            \noindent X\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try compileSource(source, engine: profile)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               ["PFX:a-1179648/0", "PFX:d-" + expected, "PFX:b-" + expected, "PFX:c-" + expected],
                               "\(profile) \(display)")
            }
        }
    }

    func testVerticalParagraphBuildsTheSpacingPrefixOnce() throws {
        let directory = fixtures.deletingLastPathComponent().appendingPathComponent("page-contribution-timing")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: directory.appendingPathComponent("expected.json")))
        for name in ["skip-and-par.tex", "depth-and-kern.tex", "inside-paragraph.tex"] {
            let entry = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            let original = try XCTUnwrap(expected.cases[name])
            XCTAssertEqual(original.exit, 0)
            XCTAssertFalse(original.trace.isEmpty)
            for engine in [BarenEngineProfile.standard, .dvi] {
                let document = try compileSource(entry, engine: engine)
                XCTAssertEqual(document.messages.filter { $0.hasPrefix("STATUS=") }, original.trace,
                               name + "/" + engine.rawValue)
                XCTAssertNoThrow(try document.classicDVI())
            }
        }
    }

    func testAProcessedSkipChangesTheSelectedPageWithoutChangingItsWidth() throws {
        let file = fixtures.deletingLastPathComponent()
            .appendingPathComponent("page-contribution-timing/at-page-edge.tex")
        let source = try String(contentsOf: file, encoding: .utf8)
        for engine in [BarenEngineProfile.standard, .dvi] {
            let doc = try compileSource(source, engine: engine)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "BC"])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, [[10_437_919], [9_323_807, 9_848_095]])
            XCTAssertNoThrow(try doc.classicDVI())
        }
    }

    func testShrinkAssignmentsIgnoreGroupingAndGlobaldefs() throws {
        try compare("pageshrink/assignment-scope-and-reset.tex")
    }
    func testShrinkCountsOnlyContributedGlueAndReadsTheOuterPageFromInnerBoxes() throws {
        try compare("pageshrink/contribution-timing.tex")
    }
    func testShrinkAssignmentHookPrecedesFurtherAccumulation() throws {
        try compare("pageshrink/assignment-hook-and-accumulation.tex")
    }
    func testDiscardedLeadingGlueDoesNotReplaceTopskipShrink() throws {
        try compare("pageshrink/topskip-and-leading-discard.tex")
    }
    func testOutputRetainsItsShrinkSnapshotThroughShipout() throws {
        try compare("pageshrink/output-lifetime.tex")
    }
    func testOutputShrinkAssignmentsResetOnlyWhenOutputEnds() throws {
        try compare("pageshrink/output-assignment.tex")
    }
    func testSavedShrinkPrimitiveSupportsDimensionExpressions() throws {
        try compare("pageshrink/saved-primitive-and-expression.tex")
    }
    func testAssignedShrinkChangesTheBreakWithoutChangingPackedNodeGlue() throws {
        let document = try compare("pageshrink/assignment-changes-break-not-node-glue.tex")
        let visible = document.pages[0].rules.filter { $0.widthSP > 0 && $0.heightSP > 0 }
        XCTAssertEqual(visible.count, 2)
        XCTAssertEqual(visible[0].heightSP, 6 * 65536)
        XCTAssertEqual(visible[1].ySP - visible[0].ySP, 8 * 65536)
    }
    func testEarlierBreakKeepsTheTriggerSnapshotRatherThanSelectedNodeTotals() throws {
        let document = try compare("pageshrink/earlier-break-output-snapshot.tex")
        XCTAssertEqual(document.pages.prefix(2).map { $0.rules.filter { $0.widthSP > 0 && $0.heightSP > 0 }.count }, [1, 1])
    }
    func testEmptyGoalAssignmentsDoNotChangeTheFirstBoxFreeze() throws {
        try compare("pagegoal/empty-and-first-box.tex")
    }
    func testGoalAssignmentsIgnoreGroupingAndGlobaldefs() throws {
        try compare("pagegoal/nonempty-assignment-scope.tex")
    }
    func testGoalAliasAndAssignmentHookObserveTheNewValue() throws {
        try compare("pagegoal/assignment-hook-and-saved-alias.tex")
    }
    func testGoalAssignmentInOutputDoesNotRepackBox255() throws {
        try compare("pagegoal/output-assignment-and-reset.tex")
    }
    func testParagraphGlueContributesBeforeTextAndSurvivesAnEmptyParagraph() throws {
        try compare("pageshrink/paragraph-shrink.tex")
    }
    func testInternalBoxAssignmentsChangeTheOuterPageBuilder() throws {
        try compare("pageshrink/inner-assignment.tex")
    }
    func testRestoredStandardOutputDoesNotDoubleCountPendingGlue() throws {
        try compare("pageshrink/restored-pending-shrink.tex")
    }
    func testEmptyClearPageOutputIncludesTopskipShrink() throws {
        try compare("pageshrink/empty-clear-output.tex")
    }
    func testEmptyRightColumnOutputIncludesTopskipShrink() throws {
        try compare("pageshrink/empty-right-output.tex")
    }
    func testClearPageEntryGroupEndsBeforeTheEmptyRightColumnShips() throws {
        let scopeFixtures = fixtures.deletingLastPathComponent().appendingPathComponent("page-state-scope")
        let source = try String(contentsOf: scopeFixtures.appendingPathComponent("empty-right-scope.tex"), encoding: .utf8)
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: scopeFixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases["empty-right-scope.tex"])
        for engine in [BarenEngineProfile.standard, .dvi] {
            let document = try compileSource(source, engine: engine)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-SCOPE:") }, expected.trace,
                           engine.rawValue)
        }
    }
    func testArithmeticCannotTargetPageBuilderDimensions() throws {
        for name in ["pageshrink/negative/advance.tex", "pagegoal/negative/advance-target.tex"] {
            XCTAssertThrowsError(try compile(name)) {
                XCTAssertTrue(String(describing: $0).contains("Expected a count or dimension register after advance"), String(describing: $0))
            }
        }
    }
    func testShrinkOverflowAndInfiniteNodeShrinkAreRejected() throws {
        XCTAssertThrowsError(try compile("pageshrink/negative/overflow.tex"))
        XCTAssertThrowsError(try compile("pageshrink/negative/infinite-shrink.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage"), String(describing: $0))
        }
    }
    func testInfiniteParagraphShrinkIsRejectedBeforeItsFirstRead() throws {
        for engine in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try compile("pageshrink/negative/infinite-paragraph.tex", engine: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage found on current page"), String(describing: $0))
            }
        }
    }
    func testInsertionOnlyGoalAssignmentHasAnExplicitBoundary() throws {
        let name = "pagegoal/boundary/insertion-only.tex"
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        for engine in [BarenEngineProfile.standard, .dvi] {
            XCTAssertThrowsError(try compile(name, engine: engine)) {
                XCTAssertTrue(String(describing: $0).contains("Page-goal assignment to an insertion-only native page is not supported"), String(describing: $0))
            }
            // An earlier body box keeps ordinary supported insertion pages
            // outside this narrowly defined first-insertion boundary.
            let withBody = source.replacingOccurrences(of: #"\insert"#, with: #"\hbox{B}\insert"#)
            let document = try compileSource(withBody, engine: engine)
            XCTAssertTrue(document.messages.contains("BAREN-GOAL:insertion-only=2621440"))
            XCTAssertTrue(document.messages.contains("BAREN-GOAL:after-box=2621440"))
        }
    }

    func testColumnDepthTransfersAtGlueOrKernButNotAtAnEarlierCut() throws {
        let directory = fixtures.deletingLastPathComponent().appendingPathComponent("column-trailing-depth")
        let tests: [(String, [[Int64]])] = [
            ("held", [[8_865_055, 14_763_295], [8_865_055]]),
            ("end-column", [[8_865_055, 12_207_391], [8_865_055]]),
            ("parpen", [[8_865_055, 14_308_184], [8_865_055]]),
            ("zero", [[8_865_055, 14_635_864], [8_865_055]]),
            ("zero-kern", [[8_865_055, 14_635_864], [8_865_055]]),
            ("kern", [[8_865_055, 14_570_328], [8_865_055]]),
            ("cost-clamp", [[8_865_055, 10_441_560], [8_865_055]]),
            ("cost-skip", [[8_865_055, 10_503_455], [8_865_055]]),
            ("cost-kern", [[8_865_055], [8_865_055], [8_865_055]])
        ]
        for (key, expected) in tests {
            let source = try String(contentsOf: directory.appendingPathComponent(key + ".tex"), encoding: .utf8)
            let doc = try compileSource(source)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, expected, key)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AgC", key)
        }
    }
}
