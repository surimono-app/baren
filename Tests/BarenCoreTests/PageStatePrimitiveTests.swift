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

    // Observed with latex and pdflatex on 10pt article. Each column
    // reports normal stretch, fil, fill, filll and shrink in scaled points.
    private func checkPageFlex(_ body: String, _ trace: [String],
                               file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\spot#1{\immediate\write16{PFX:#1:\number\pagestretch/\number\pagefilstretch/\number\pagefillstretch/\number\pagefilllstretch/\number\pageshrink}}
        \begin{document}
        \#(body)
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compileSource(source, engine: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, trace.map { "PFX:" + $0 },
                           "\(profile)", file: file, line: line)
        }
    }

    func testPageStretchWaitsForContributionAndKeepsOrdersSeparate() throws {
        try checkPageFlex(#"""
        \topskip=10pt plus2pt minus3pt
        \spot{empty}\noindent A\par\spot{line}\vskip0pt plus1pt minus2pt\spot{a}\vfil\spot{b}\vfill\spot{c}
        \vskip0pt plus7filll\penalty9999\spot{d}\newpage\spot{reset}\noindent X
        """#, ["empty:0/0/0/0/0", "line:131072/0/0/0/196608", "a:131072/0/0/0/196608",
               "b:131072/0/0/0/196608", "c:131072/0/0/0/196608",
               "d:196608/65536/65536/458752/327680", "reset:0/0/0/0/0"])
    }

    func testPageStretchInAParagraphIncludesOnlyTheAdmittedInterlineGlue() throws {
        try checkPageFlex(#"""
        \topskip=10pt plus2pt minus3pt\baselineskip=12pt plus4fill\parskip=1pt plus5fil
        \noindent A\par\vskip2pt plus4fil\kern1pt\spot{k}\penalty9999\spot{p}\noindent B\spot{par}\par\spot{after}
        """#, ["k:131072/0/0/0/196608", "p:131072/262144/0/0/196608",
               "par:131072/589824/0/0/196608", "after:131072/589824/262144/0/196608"])
    }

    func testPageStretchAtOutputIncludesTheNewpageFillOnlyWhenPresent() throws {
        try checkPageFlex(#"""
        \let\origcol\@makecol\def\@makecol{\spot{output}\origcol}
        \noindent A\par\penalty-10000\spot{empty}\noindent B\par\newpage\spot{empty}
        """#, ["output:0/0/0/0/0", "empty:0/0/0/0/0", "output:0/65536/0/0/0", "empty:0/0/0/0/0"])
        try checkPageFlex(#"""
        \let\origcol\@makecol\def\@makecol{\spot{output}\origcol}
        \noindent A\par\vskip0pt plus-1fil\vfill\penalty9999\spot{before}\newpage\spot{reset}\noindent B
        """#, ["before:0/-65536/65536/0/0", "output:0/0/65536/0/0", "reset:0/0/0/0/0", "output:0/65536/0/0/0"])
    }

    func testExplicitOutputRetainsAllStretchOrdersUntilTheRoutineReturns() throws {
        try checkPageFlex(#"""
        \output{\spot{output}\shipout\box255\spot{after}}
        \hbox{A}\vskip0pt plus3pt minus2pt\vskip0pt plus2fil\penalty-10000
        \spot{empty}\hbox{B}\spot{next}\vskip0pt plus4filll\penalty-10000
        """#, ["output:196608/131072/0/0/131072", "after:196608/131072/0/0/131072",
               "empty:0/0/0/0/0", "next:0/0/0/0/0", "output:0/0/0/262144/0", "after:0/0/0/262144/0",
               "output:0/0/0/0/0", "after:0/0/0/0/0"])
    }

    func testPageStretchIncludesTheFootnoteInsertionOnce() throws {
        try checkPageFlex(#"""
        \let\origcol\@makecol\def\@makecol{\spot{output}\origcol}
        \skip\footins=9pt plus4pt minus2pt
        \noindent A\par\insert\footins{\hbox{C}}\penalty9999\spot{a}\vfill\penalty9999\spot{b}\newpage\spot{empty}\noindent B
        """#, ["a:262144/0/0/0/131072", "b:262144/0/65536/0/131072",
               "output:262144/65536/65536/0/131072", "empty:0/0/0/0/0", "output:0/65536/0/0/0"])
    }

    func testPageStretchAssignmentsAreNotSilentlyConsumed() throws {
        for name in ["pagestretch", "pagefilstretch", "pagefillstretch", "pagefilllstretch"] {
            for body in [#"A\par\\#(name)=2pt B"#,
                         #"\output{\\#(name)=2pt\shipout\box255}\hbox{A}\penalty-10000"#] {
                let source = #"\documentclass{article}\begin{document}"# + body + #"\end{document}"#
                for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                    XCTAssertThrowsError(try compileSource(source, engine: profile)) {
                        let message = String(describing: $0)
                        XCTAssertTrue(message.contains("Unsupported") && message.contains("\\" + name), message)
                    }
                }
            }
        }
    }

    // Observed with latex and pdflatex, 10pt article. Each pair is
    // \pagetotal / \pageshrink in sp. Test both drivers after a held kern.
    private func checkDisplayRegisters(_ body: String, trace: [String],
                                       file: StaticString = #filePath, line: UInt = #line) throws {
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
        \#(body)\noindent X\par\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try compileSource(source, engine: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:a-1179648/0"] + trace.map { "PFX:" + $0 },
                           "\(profile) \(body)", file: file, line: line)
        }
    }

    func testPageRegistersIncludeDisplayTailBeforeTheNextToken() throws {
        let examples = [
            (#"\[2+3\]"#, "3134805/655360"),
            (#"\noindent T$$2+3$$"#, "2807125/196608"),
            (#"\noindent T$$2+3\eqno(1)$$"#, "2916352/196608"),
            (#"\noindent T$$\halign{#\cr A\cr B\cr}$$"#, "4456448/655360")
        ]
        for (display, expected) in examples {
            try checkDisplayRegisters(display + #"\spot{d}\par\spot{b}\penalty10000\spot{c}"#,
                                      trace: ["d-" + expected, "b-" + expected, "c-" + expected])
        }
    }

    func testDisplayRegistersWithResumedTextDetachedTagsAndForcedBreaks() throws {
        let examples = [
            (#"\noindent T$$2+3$$"#, "2807125/196608", "3538944/196608"),
            (#"\belowdisplayshortskip=0pt minus2pt\noindent T$$2+3$$"#, "2413909/131072", "3145728/131072"),
            (#"\noindent T$$2+3$$Z$$4+5$$"#, "4773205/393216", "5505024/393216"),
            (#"\hsize=60pt\noindent T$$a+b+c+d+e+f\eqno(1)$$"#, "3801088/327680", "4587520/327680"),
            (#"\hsize=60pt\noindent T$$a+b+c+d+e+f\leqno(1)$$"#, "3928519/327680", "4587520/327680"),
            (#"\postdisplaypenalty=-10000\noindent T$$2+3$$"#, "0/0", "655360/0"),
            (#"\postdisplaypenalty=-10000\noindent T$$\halign{#\cr A\cr B\cr}$$"#, "0/0", "655360/0")
        ]
        for (display, during, after) in examples {
            try checkDisplayRegisters(display + #"\spot{d}Y\spot{e}\par\spot{f}\penalty10000\spot{c}"#,
                                      trace: ["d-" + during, "e-" + during, "f-" + after, "c-" + after])
        }
    }

    func testInnerDisplayKeepsOuterPageRegistersWhileGroupingDoesNotHideContributions() throws {
        let tail = #"\spot{d}Y\spot{e}\par\spot{f}\penalty10000\spot{c}"#
        let body = #"\noindent T$$2+3$$\spot{i}Y\par\spot{j}"#
        try checkDisplayRegisters(#"\setbox0=\vbox{"# + body + #"}\relax"# + tail, trace: [
            "i-1179648/0", "j-1179648/0", "d-1179648/0", "e-983040/0", "f-1572864/0", "c-1572864/0"
        ])
        try checkDisplayRegisters("{" + body + "}" + tail, trace: [
            "i-2807125/196608", "j-3538944/196608", "d-3538944/196608", "e-3538944/196608",
            "f-4325376/196608", "c-4325376/196608"
        ])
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
