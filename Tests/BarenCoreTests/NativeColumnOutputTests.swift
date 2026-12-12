import Foundation
import XCTest
@testable import BarenCore

final class NativeColumnOutputTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP: Int64
            let xSP: Int64
            let ySP: Int64
            let advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP: Int64
            let ySP: Int64
            let widthSP: Int64
            let heightSP: Int64
        }
        struct Page: Decodable {
            let widthSP: Int64
            let heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let firstColumnTrace: [String]
            let trace: [String]
            let referenceDocument: Document
        }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-column-handoff")
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{plain}
    """#
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial], fontProfile: .computerModern)
    }
    private func inTextColumn(_ body: String, action: String = "", before: String = "") throws -> PageDocument {
        let source = #"""
        \documentclass{article}\makeatletter
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \intextsep=12pt plus 2pt minus 2pt
        \newbox\held\let\kernelmake\@makecol
        \def\@makecol{%
          \typeout{MID:\meaning\@midlist}%
          \typeout{FLAGS:\the\count\bx@A/\the\count\bx@B}%
          \#(action)\kernelmake
          \typeout{AFTER:\meaning\@midlist}}
        \pagestyle{empty}\#(before)
        \begin{document}
        \#(body)
        \par\clearpage
        \end{document}
        """#
        return try compile(source)
    }

    private let here = #"""
    \noindent Ag\par
    \begin{figure}[h]
    \noindent Float\write16{FLOAT:one}
    \end{figure}
    \noindent Bg
    """#

    func testInTextBoxRetainsOriginalChildrenAndRegisters() throws {
        let doc = try inTextColumn(here)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "AgFloatBg")
        // The pinned article output places all three baselines independently.
        let rows = Set(doc.pages.flatMap(\.runs).map(\.ySP)).sorted()
        XCTAssertEqual(rows.map { $0 - rows[0] }, [0, 1_368_974, 2_814_407])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MID:") }, [#"MID:macro:->\@elt \bx@A "#])
        XCTAssertTrue(doc.messages.contains("FLAGS:49/0"))
        XCTAssertTrue(doc.messages.contains("AFTER:macro:->"))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one"])
    }

    func testInTextBoxFollowsCopyDiscardAndRepacking() throws {
        for (action, text, calls) in [
            (#"\setbox\held\copy255\setbox255\vbox{\box\held\box255}"#, "AgFloatBgAgFloatBg", 2),
            (#"\setbox\held\box255\setbox255\vbox{\hbox{Only}}"#, "Only", 0),
            (#"\setbox255\vbox{\unvbox255\kern3pt}\wd255=300pt"#, "AgFloatBg", 1)
        ] {
            let doc = try inTextColumn(here, action: action)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), text)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FLOAT:") }, Array(repeating: "FLOAT:one", count: calls))
        }
    }

    func testInlineFloatMigratesAfterBothWritesOnItsContainingLine() throws {
        let doc = try inTextColumn(#"""
        \noindent Ag\write16{MARK:L1} \begin{figure}[h]\noindent Float\write16{FLOAT:one}\end{figure}\write16{MARK:L2} text A text B text C text D text E text F text G text H text I text J text K text L text M text N text O text P text Q text R text S text T\par\noindent Bg
        """#)
        let trace = doc.messages.filter { $0.hasPrefix("MARK:") || $0.hasPrefix("FLOAT:") }
        XCTAssertEqual(trace, ["MARK:L1", "MARK:L2", "FLOAT:one"])
        let page = try XCTUnwrap(doc.pages.first)
        let start = try XCTUnwrap(page.runs.first)
        let text = try XCTUnwrap(page.runs.first { $0.text == "t" })
        XCTAssertEqual(text.xSP - start.xSP, 1_254_864)
        let rows = Set(page.runs.map(\.ySP)).sorted()
        XCTAssertEqual(rows.map { $0 - start.ySP }, [0, 1_368_974, 2_814_407, 3_600_839])
    }

    func testInTextBoxesRetainOrderAcrossPageBreaksAndReleaseTheirRegisters() throws {
        let second = here.replacingOccurrences(of: "one", with: "two")
        let combined = try inTextColumn(here + #"\par "# + second)
        XCTAssertTrue(combined.messages.contains(#"MID:macro:->\@elt \bx@A \@elt \bx@B "#))
        XCTAssertTrue(combined.messages.contains("FLAGS:49/49"))
        XCTAssertEqual(combined.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one", "FLOAT:two"])
        let split = try inTextColumn(here + #"\clearpage "# + second)
        XCTAssertEqual(split.pages.count, 2)
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("MID:") },
                       [#"MID:macro:->\@elt \bx@A "#, #"MID:macro:->\@elt \bx@B "#])
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("FLOAT:") }, ["FLOAT:one", "FLOAT:two"])
    }

    func testInTextTransferDoesNotHideOtherQueuesOrReplacementOutput() throws {
        for option in ["t", "b", "p"] {
            XCTAssertThrowsError(try inTextColumn(here.replacingOccurrences(of: "[h]", with: "[" + option + "]"))) {
                XCTAssertTrue(String(describing: $0).contains("Floating material requires a separate ownership handoff"), "\($0)")
            }
        }
        XCTAssertThrowsError(try inTextColumn(here, before: #"\output{\shipout\box255}"#)) {
            XCTAssertTrue(String(describing: $0).contains("custom output routine"), "\($0)")
        }
    }

    @discardableResult
    private func compare(_ name: String) throws -> PageDocument {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        let document = try compile(String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8))
        let trace = document.messages.filter { $0.hasPrefix("COL:") }
        XCTAssertEqual(trace, row.trace, name)
        XCTAssertEqual(document.pages.count, row.referenceDocument.pages.count, name)
        for (page, original) in zip(document.pages, row.referenceDocument.pages) {
            XCTAssertEqual(page.widthSP, original.widthSP, name)
            XCTAssertEqual(page.heightSP, original.heightSP, name)
            XCTAssertEqual(page.runs.map {
                Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                    xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
            }, original.runs, name)
            XCTAssertEqual(page.rules.map {
                Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
            }, original.rules, name)
            XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                original.paintOrder, name)
        }
        return document
    }

    func testOneLineReachesThePhysicalPage() throws { try compare("01-one-line.tex") }
    func testNaturalCutsPreserveEveryFollowingPage() throws { try compare("02-natural-deep-tail.tex") }
    func testEntryCallbackChangesTheCurrentHelper() throws { try compare("03-entry-current-meaning.tex") }
    func testCopiesShipTheirOwnWrites() throws {
        let document = try compare("04-copy-output-writes.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipped=") }.count, 2)
    }
    func testDiscardedBodyDoesNotShipItsOldWrites() throws {
        let document = try compare("05-discard-output-write.tex")
        XCTAssertFalse(document.messages.contains { $0.hasPrefix("COL:shipped=") })
    }
    func testLastboxAndSplitKeepOriginalNodes() throws { try compare("06-lastbox-and-split.tex") }
    func testRepackingPreservesNaturalGlue() throws { try compare("07-natural-glue-repacking.tex") }
    func testLeadingWhatsitsKeepTheZeroGlyphPage() throws { try compare("08-leading-whatsit-cut.tex") }
    func testBaseFolioPosition() throws { try compare("09-frame-base.tex") }
    func testNaturalReturnedHeightMovesTheFolio() throws { try compare("10-frame-returned-kern.tex") }
    func testFixedReturnedHeightKeepsTheFolio() throws { try compare("13-frame-fixed-height.tex") }
    func testChainedAssignmentsSeeBoxOwnership() throws { try compare("14-chained-assignment.tex") }
    func testOuterHBoxKeepsItsOwnWidth() throws { try compare("15-outer-hbox.tex") }
    func testOutputGroupLifetimeIncludesPhysicalWrites() throws { try compare("16-output-group-aftertokens.tex") }
    func testReturnedDepthMovesTheFolio() throws { try compare("17-frame-returned-depth.tex") }

    func testOuterBoxesDoNotAcquireParagraphStretch() throws {
        let source = try String(contentsOf: fixtures.deletingLastPathComponent()
                                .appendingPathComponent("outer-box-paragraph-stretch/main.tex"),
                                encoding: .utf8)
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 1)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.compactMap(\.texSlot), [65, 66, 67, 68, 69])
        let first = try XCTUnwrap(page.runs.first)
        // Observed in the pinned pdfTeX DVI, not calculated from this layout:
        // B/C are outer hboxes; only D/E and the explicit vskip add stretch.
        XCTAssertEqual(page.runs.map { $0.ySP - first.ySP },
                       [0, 786_432, 1_572_864, 3_320_491, 4_587_520])
        XCTAssertTrue(page.rules.isEmpty)
    }

    func testLocalMaximumDepthIsVisibleToShipoutAndRestoredForFollowingColumns() throws {
        let document = try compare("19-local-maxdepth-restoration.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipmaxdepth=") },
            Array(repeating: "COL:shipmaxdepth=0", count: 3))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:bodymaxdepth=") },
            ["COL:bodymaxdepth=327680"])
    }
    func testGlobalMaximumDepthPersistsIntoFollowingColumns() throws {
        let document = try compare("20-global-maxdepth-persistence.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:shipmaxdepth=") },
            Array(repeating: "COL:shipmaxdepth=0", count: 3))
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("COL:bodymaxdepth=") },
            ["COL:bodymaxdepth=0"])
    }

    func testReturnedIgnoreDepthRemainsExplicitBeforePhysicalOutput() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("18-ignore-depth-boundary.tex"), encoding: .utf8)
        for depth in ["-1000pt", "-1001pt"] {
            let program = source.replacingOccurrences(of: "-1000pt", with: depth)
            XCTAssertThrowsError(try compile(program)) {
                XCTAssertTrue(String(describing: $0).contains(
                    "Returned native column depth at or below -1000pt is unsupported"), String(describing: $0))
            }
        }
    }

    func testGloballySavedHelperBoxCanBeUsedOnTheFollowingPage() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \newbox\SavedHelperBox\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\global\setbox\SavedHelperBox\hbox{Z}}
        \begin{document}A\newpage\copy\SavedHelperBox\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(try XCTUnwrap(document.pages.dropFirst().first).runs.compactMap(\.texSlot), [90])
    }
    func testHelperLocalDefinitionsRemainVisibleToShipoutHooks() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter
        \def\ColumnScope{outside}\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\def\ColumnScope{inside}}
        \AddToHook{shipout/before}{\typeout{SCOPE:hook=\ColumnScope}}
        \begin{document}A\newpage\typeout{SCOPE:body=\ColumnScope}B\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("SCOPE:") },
            ["SCOPE:hook=inside", "SCOPE:body=outside", "SCOPE:hook=inside"])
    }
    func testColorOnlyCarriedPrefixSurvivesBodyReplacement() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\textheight=20pt\makeatletter
        \let\OriginalColumn\@makecol\def\@makecol{\OriginalColumn}
        \begin{document}
        \noindent A\par\vskip0pt plus1fil\penalty-300
        \special{color rgb .25 .5 .75}\special{color push gray .5}
        \vskip100pt\penalty0
        \noindent B\special{color pop}C\special{color rgb 0 0 0}D
        \end{document}
        """#
        let original = try compile(source.replacingOccurrences(of: #"\def\@makecol{\OriginalColumn}"#, with: ""))
        let actual = try compile(source)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func explicitPaintOrder(_ pages: [BarenPage]) -> [BarenPage] {
            pages.map { original in
                var page = original
                page.trackPaintOrder()
                return page
            }
        }
        XCTAssertEqual(try encoder.encode(explicitPaintOrder(actual.pages)),
                       try encoder.encode(explicitPaintOrder(original.pages)))
    }
    func testMarkOnlyParagraphRetainsItsEmptyLineAndFollowingBaseline() throws {
        let document = try compile(#"\documentclass{article}\pagestyle{empty}\begin{document}\noindent\mark{A}\par X\end{document}"#)
        XCTAssertEqual(document.pages.count, 1)
        let run = try XCTUnwrap(document.pages.first?.runs.first)
        XCTAssertEqual(document.pages.first?.runs.count, 1)
        XCTAssertEqual(run.texSlot, 88)
        XCTAssertEqual(run.xSP, 9782559)
        XCTAssertEqual(run.ySP, 9651487)
    }
    func testPersistentParagraphChangesRemainExplicit() throws {
        let source = #"""
        \documentclass{article}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\global\parindent=42pt}
        \begin{document}A\newpage B\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Persistent layout changes in a native column helper"), String(describing: $0))
        }
        for assignment in [#"\global\clubpenalty=701"#, #"\global\nullfont"#] {
            let changed = source.replacingOccurrences(of: #"\global\parindent=42pt"#, with: assignment)
            XCTAssertThrowsError(try compile(changed)) {
                XCTAssertTrue(String(describing: $0).contains("Persistent layout changes in a native column helper"), String(describing: $0))
            }
        }
    }
    func testHelperPageStateAssignmentRemainsVisibleToPhysicalShipout() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\pagegoal=60pt\pageshrink=4pt}
        \AddToHook{shipout/before}{\typeout{PAGE:ship=\number\pagegoal/\number\pageshrink}}
        \begin{document}A\newpage B\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PAGE:") },
            ["PAGE:ship=3932160/262144", "PAGE:ship=3932160/262144"])
    }
    func testHyphenationTableChangesRemainExplicit() throws {
        let source = #"""
        \documentclass{article}\makeatletter\let\OriginalColumn\@makecol
        \def\@makecol{\OriginalColumn\hyphenation{un-broken}}
        \begin{document}A\newpage B\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Hyphenation table changes in a native column helper"), String(describing: $0))
        }
    }
}
