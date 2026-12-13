import Foundation
import XCTest
@testable import BarenCore

final class StandardOutputStateTests: XCTestCase {
    private func frozen(_ name: String, folder: String = "standard-output-state") throws -> PageDocument {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/" + folder)
        let original = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let document = try compileArticle(original)
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
            as! [String: [String: Any]]
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") }, expected[name]!["trace"] as! [String], name)
        return document
    }

    private func compileArticle(_ original: String) throws -> PageDocument {
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            .replacingOccurrences(of: #"\documentclass[twocolumn]{article}"#, with: #"\documentclass{probe}\twocolumn"#)
        // Unit tests provide article's relevant class defaults; the external
        // verifier loads unchanged article.cls and compares the original DVI.
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                         fontProfile: .computerModern)
    }

    func testStandardAdjustedBreaksKeepColumnFootnoteAndFloatSupport() throws {
        let notes = #"""
        \makeatletter
        \def\footnotesize{\@setfontsize\footnotesize{8}{9.5}}
        \footnotesep=6.65pt\skip\footins=9pt plus4pt minus2pt
        \def\footnoterule{\kern-3pt\hrule width.4\columnwidth\kern2.6pt}
        \long\def\@makefntext#1{\parindent1em\noindent\hbox to1.8em{\hss\@makefnmark}#1}
        \makeatother
        """#
        for (preamble, template) in [
            (#"\documentclass[twocolumn]{article}"#, "@"),
            (#"\documentclass{article}"# + notes, #"Q\footnote{note} @"#),
            (#"\documentclass{article}"# + notes, #"@ \footnote{note}"#),
            (#"\documentclass{article}"#, #"\begin{figure}[t]@\end{figure}X"#),
            (#"\documentclass{article}"#, #"\begin{figure}[p]F\end{figure}@"#)
        ] {
            for br in [#"\\"#, #"\\*"#, #"\\[2pt]"#, #"\\*[-1pt]"#] {
                let body = template.replacingOccurrences(of: "@", with: "A" + br + "B" + #"\\"# + "C")
                let doc = try compileArticle(preamble + #"\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#)
                let runs = doc.pages.flatMap(\.runs)
                let a = try XCTUnwrap(runs.first { $0.text == "A" }, body)
                let b = try XCTUnwrap(runs.first { $0.text == "B" }, body)
                let c = try XCTUnwrap(runs.first { $0.text == "C" }, body)
                let extra: Int64 = br.contains("2pt") ? 2 : br.contains("-1pt") ? -1 : 0
                XCTAssertEqual(b.ySP - a.ySP, c.ySP - b.ySP + extra * 65_536, body)
            }
        }
    }

    func testMidPageMaximumDepthUsesTheCurrentRegisterOnlyForNewpageCancellation() throws {
        XCTAssertEqual(try frozen("mid-page-maxdepth").pages.count, 2)
    }

    func testFloatOnlyPageRetainsDepthUntilTheFollowingBodyPageIsMade() throws {
        XCTAssertEqual(try frozen("output-float-deadcycles").pages.count, 2)
    }

    func testFloatOnlyPageRestoresVerticalSizeForTheFollowingBodyPage() throws {
        XCTAssertEqual(try frozen("output-float-vsize").pages.count, 2)
    }

    func testMaximumDepthAssignedBeforeTheFirstBoxFreezesThatPagesLimit() throws {
        XCTAssertEqual(try frozen("maxdepth-before-page").pages.count, 2)
    }

    func testBeginDocumentSavesDepthBetweenTheBeginAndEndHooks() throws {
        XCTAssertEqual(try frozen("maxdepth-begin-hooks").pages.count, 2)
    }

    func testColumnOutputRestoresMaximumDepthGloballyAcrossTheBodyGroup() throws {
        XCTAssertEqual(try frozen("maxdepth-local-group").pages.count, 2)
    }

    func testLeftColumnRestoresDepthBeforeThePhysicalPageShips() throws {
        XCTAssertEqual(try frozen("maxdepth-two-columns").pages.count, 2)
    }

    func testOutputReadsTheCurrentSavedDepthRegisterAndItsLocalRestoration() throws {
        XCTAssertEqual(try frozen("maxdepth-saved-register").pages.count, 2)
    }

    func testNewpageCancelsTheAssignedPreviousDepthWithoutChangingHeldBoxDepth() throws {
        XCTAssertEqual(try frozen("maxdepth-prevdepth").pages.count, 4)
    }

    func testNaturalBreaksRestoreTheDepthForContributedMaterialOnFollowingPages() throws {
        XCTAssertEqual(try frozen("maxdepth-natural").pages.count, 3)
    }

    func testOutputEntryConsumesAfterassignmentBeforePageCounterAdvance() throws {
        XCTAssertEqual(try frozen("pending-hook", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testOutputEntryReadsTheUnrestoredDepthAndOriginalDimensions() throws {
        XCTAssertEqual(try frozen("pending-entry-state", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testOutputEntryObservesItsInternalVerticalListAndOutputGroup() throws {
        XCTAssertEqual(try frozen("pending-entry-primitives", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testEachColumnConsumesItsPendingAssignmentBeforeThePhysicalSheetShips() throws {
        XCTAssertEqual(try frozen("pending-two-columns", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testEntryLocalResetDefinitionAppliesToThisPageAndThenRestores() throws {
        XCTAssertEqual(try frozen("pending-reset-redefinition", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testAftergroupAttachedToTheOutputGroupIsDiscardedAsInTeX() throws {
        XCTAssertEqual(try frozen("pending-aftergroup", folder: "standard-output-afterassignment").pages.count, 2)
    }

    func testEmptyClearpageRunsTheSpecialOutputEntryWithoutRestoringMaximumDepth() throws {
        XCTAssertEqual(try frozen("pending-empty-clear", folder: "standard-output-afterassignment").pages.count, 1)
    }

    func testNaturalOutputConsumesPendingAssignmentAndResetsDeadcyclesAtShipout() throws {
        XCTAssertEqual(try frozen("pending-natural-paragraph", folder: "standard-output-afterassignment").pages.count, 4)
    }

    func testClearpageHasASpecialOutputCycleAfterPhysicalShipout() throws {
        XCTAssertEqual(try frozen("clearpage-deadcycles").pages.count, 3)
    }

    func testChangedMakeColumnIsNotSilentlySkippedAtAnExplicitPageBreak() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \def\@makecol{\typeout{BAREN-MAKECOL:EXECUTED}}
        Alpha\newpage
        \let\@makecol\undefined Bravo\end{document}
        """#
        XCTAssertThrowsError(try compileArticle(source)) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }

    func testChangedMakeColumnIsNotSilentlySkippedAtANaturalPageBreak() throws {
        let source = #"""
        \documentclass{article}\textheight=24pt
        \begin{document}\makeatletter\def\@makecol{\relax}
        A\par B\par C\par D\par E\par F\par
        \let\@makecol\undefined\end{document}
        """#
        XCTAssertThrowsError(try compileArticle(source)) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }

    func testOutputEntryCannotInstallAnIgnoredMakeColumn() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\replacecolumn{\def\@makecol{\relax}}
        \begin{document}Alpha\afterassignment\replacecolumn\newpage Bravo\end{document}
        """#
        XCTAssertThrowsError(try compileArticle(source)) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }

    func testMakeColumnRestoredBeforeOutputDoesNotChangeAcceptedPages() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \let\savedcolumn\@makecol\def\@makecol{\relax}\let\@makecol\savedcolumn
        Alpha\newpage Bravo\end{document}
        """#
        XCTAssertEqual(try compileArticle(source).pages.count, 2)
    }

    func testStandardOutputRejectsTheOriginalDeadcycleLimit() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/standard-output-invalid")
        let source = try String(contentsOf: folder.appendingPathComponent("output-loop-limit.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compileArticle(source)) { error in
            XCTAssertTrue(String(describing: error).contains("Output loop: 1 consecutive dead cycles"), String(describing: error))
        }
    }

    func testUnsupportedEntryEffectsRemainExplicitOriginalValidBoundaries() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/standard-output-afterassignment-unsupported")
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("expected.json")))
            as! [String: [String: Any]]
        for (name, record) in expected {
            let source = try String(contentsOf: folder.appendingPathComponent(name + ".tex"), encoding: .utf8)
            if record["supported"] as? Bool == true {
                let document = try compileArticle(source)
                XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") }, record["trace"] as? [String], name)
                XCTAssertEqual(document.pages.count, 2, name)
                continue
            }
            XCTAssertThrowsError(try compileArticle(source)) { error in
                XCTAssertTrue(String(describing: error).contains(record["diagnostic"] as! String), String(describing: error))
            }
        }
    }
}
