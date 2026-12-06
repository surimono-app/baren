import XCTest
import BarenParagraph
@testable import BarenCore

final class ExplicitDiscretionaryTests: XCTestCase {
    private func page(_ body: String, width: Int = 150, settings: String = "") throws -> BarenPage {
        let source = #"\documentclass{baren}\begin{document}\parindent=0pt\rightskip=0pt plus 1fil\hsize="#
            + String(width) + "pt " + settings + #"\noindent "# + body + #"\par\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                           fontProfile: .computerModern)
        return try XCTUnwrap(document.pages.first)
    }

    private func lines(_ page: BarenPage) -> [String] {
        let grouped = Dictionary(grouping: page.runs, by: \.ySP)
        return grouped.keys.sorted().map { grouped[$0]!.map(\.text).joined() }
    }

    // pdfTeX 1.40.26, LaTeX2e 2024-11-01 pl2, Computer Modern 10pt.
    func testOriginalTwentyPointMathFrontier() throws {
        let result = try page(#"$AB\discretionary{}{}{}CD+EF$"#, width: 20)
        XCTAssertEqual(lines(result), ["AB", "CD+", "EF"])
        let origin = try XCTUnwrap(result.runs.first)
        XCTAssertEqual(result.runs.map { $0.xSP - origin.xSP }, [0, 491521, 0, 515276, 1076064, 0, 521556])
    }

    func testAlternativeListsAreRestrictedHorizontalMaterial() throws {
        let result = try page(#"$A\discretionary{Q}{R}{}\kern4pt BC$"#, settings: #"\hyphenpenalty=-10000 "#)
        XCTAssertEqual(lines(result), ["AQ", "RBC"])
        XCTAssertEqual(result.runs.map(\.texFont), ["cmmi10", "cmr10", "cmr10", "cmmi10", "cmmi10"])
        XCTAssertEqual(result.runs[3].xSP - result.runs[2].xSP, 482418 + 4 * 65536)
    }

    func testEmptyPreBreakUsesExplicitHyphenPenaltyAndEmptyPostDiscardsGlue() throws {
        let result = try page(#"$A\discretionary{}{}{}\kern4pt BC$"#,
                              settings: #"\hyphenpenalty=10000 \let\p\exhyphenpenalty\p=-10000 "#)
        XCTAssertEqual(lines(result), ["A", "BC"])
        XCTAssertEqual(result.runs[0].xSP, result.runs[1].xSP)
    }

    func testTextUsesReplacementOrTheTwoBrokenLists() throws {
        let body = #"A\discretionary{Q}{R}{S}BC"#
        XCTAssertEqual(lines(try page(body, settings: #"\hyphenpenalty=10000 "#)), ["ASBC"])
        XCTAssertEqual(lines(try page(body, settings: #"\hyphenpenalty=-10000 "#)), ["AQ", "RBC"])
        XCTAssertEqual(lines(try page(#"A\discretionary{}{X}{Y}"#, settings: #"\exhyphenpenalty=-10000 "#)), ["A", "X"])
    }

    func testNestedMathAndPackedTextTakeTheUnbrokenAlternative() throws {
        let result = try page(#"$A{B\discretionary{K}{L}{}C}D$\hbox{E\discretionary{F}{G}{H}I}"#,
                              settings: #"\hyphenpenalty=-10000 "#)
        XCTAssertEqual(lines(result), ["ABCDEHI"])
    }

    func testMathRejectsNonemptyReplacementEvenWhenItHasZeroWidth() {
        XCTAssertThrowsError(try page(#"$A\discretionary{}{}{\kern0pt}B$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Illegal math"))
        }
    }

    func testTopLevelGlueIsIllegalButGlueInsideABoxIsValid() throws {
        XCTAssertThrowsError(try page(#"A\discretionary{a b}{}{}B"#)) {
            XCTAssertTrue(String(describing: $0).contains("discretionary list"))
        }
        let result = try page(#"$A\discretionary{\hbox{a b}}{}{}B$"#, settings: #"\hyphenpenalty=-10000 "#)
        XCTAssertEqual(lines(result), ["Aab", "B"])
    }
    func testAlternativeTextHasItsOwnFontAndGroupButRunsGlobalAssignments() throws {
        let body = #"\def\w{N}\let\cut\discretionary $A\cut{\def\w{P}\bfseries\w}{\w\gdef\w{G}}{}B$\w"#
        let result = try page(body, settings: #"\hyphenpenalty=-10000 "#)
        XCTAssertEqual(lines(result), ["AP", "NBG"])
        XCTAssertEqual(result.runs.map(\.texFont), ["cmmi10", "cmbx10", "cmr10", "cmmi10", "cmr10"])
    }

    func testGroupedMaterialAndZeroWidthNodesCountInReplacementLimit() throws {
        let short = String(repeating: "b", count: 255)
        XCTAssertEqual(lines(try page("A\\discretionary{}{}{"+short+"}Z", width: 1600)), ["A"+short+"Z"])
        XCTAssertThrowsError(try page("A\\discretionary{}{}{"+short+"b}Z")) {
            XCTAssertTrue(String(describing: $0).contains("too long"))
        }
        let boxed = "A\\discretionary{}{}{\\hbox{"+short+"bbbb}}Z"
        XCTAssertEqual(lines(try page(boxed, width: 1600)), ["A"+short+"bbbbZ"])
    }

    func testEmptyAndZeroWidthPostListsDifferBeforeGlue() throws {
        let settings = #"\hyphenpenalty=-10000 "#
        let empty = try page(#"$A\discretionary{P}{}{}\kern2pt B$"#, settings: settings)
        let node = try page(#"$A\discretionary{P}{\kern0pt}{}\kern2pt B$"#, settings: settings)
        XCTAssertEqual(empty.runs.last?.xSP, empty.runs.first?.xSP)
        XCTAssertEqual(try XCTUnwrap(node.runs.last).xSP - XCTUnwrap(node.runs.first).xSP, 2 * 65536)
    }

    func testVisibleHyphensAndLigatedDashesKeepTheirInkAtTheBreak() throws {
        let result = try page("A--B---C----D", settings: #"\exhyphenpenalty=-10000 "#)
        let grouped = Dictionary(grouping: result.runs, by: \.ySP)
        XCTAssertEqual(grouped.keys.sorted().map { grouped[$0]!.compactMap(\.texSlot) },
                       [[65, 123], [66, 124], [67, 124], [45], [68]])
        XCTAssertEqual(lines(try page(#"$A\-B$"#, settings: #"\hyphenpenalty=-10000 "#)), ["A-", "B"])
    }

    func testChosenBranchControlsDeferredWritesAndPackedBoxesAreReusable() throws {
        let source = #"\documentclass{baren}\begin{document}\rightskip=0pt plus 1fil\hyphenpenalty=-10000 \noindent A\discretionary{\hbox{\write16{BEFORE}P}}{\hbox{\write16{AFTER}Q}}{\hbox{\write16{UNUSED}R}}B\par\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { ["BEFORE", "AFTER", "UNUSED"].contains($0) }, ["BEFORE", "AFTER"])
    }

    func testVruleInheritsTheDimensionsOfTheChosenLineOrStoredBox() throws {
        let result = try page(#"\setbox0=\hbox{\vrule g}\ht0=14pt\dp0=6pt A\copy0B"#)
        let rule = try XCTUnwrap(result.rules.first)
        XCTAssertEqual(rule.widthSP, 26_214)
        XCTAssertEqual(rule.heightSP, 20 * 65_536)
        XCTAssertEqual(rule.ySP, try XCTUnwrap(result.runs.first).ySP - 14 * 65_536)

        let branch = try page(#"g\discretionary{\vrule width2pt height13pt}{\vrule width3pt depth5pt}{}B"#,
                              settings: #"\hyphenpenalty=-10000 "#)
        XCTAssertEqual(branch.rules.map(\.widthSP), [2 * 65_536, 3 * 65_536])
        XCTAssertEqual(branch.rules.map(\.heightSP), [13 * 65_536 + 127_431, 447_828 + 5 * 65_536])
    }

    func testDirectionNodePreservesGlueOnlyInTheUpTeXProfile() throws {
        let source = #"\documentclass{baren}\begin{document}\exhyphenpenalty=-10000\rightskip=0pt plus 1fil\noindent $A\discretionary{}{}{}\mskip9mu C$\par\end{document}"#
        for (profile, advance) in [(BarenEngineProfile.standard, Int64(0)), (.upTeX, 327_672)] {
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern,
                                             engineProfile: profile)
            let runs = try XCTUnwrap(document.pages.first).runs
            XCTAssertEqual(runs.map(\.text), ["A", "C"])
            XCTAssertEqual(runs[1].xSP - runs[0].xSP, advance)
        }
    }

    func testItalianPatternsAndExplicitExceptionsUseTheSelectedLanguage() throws {
        let settings = #"\pretolerance=-1\lefthyphenmin=2\righthyphenmin=2\makeatletter\language=\l@italian "#
        XCTAssertEqual(TeXHyphenator.italian.patternCount, 355)
        let body = "X rappresentazione linguaggio sillabazione"
        XCTAssertEqual(lines(try page(body, width: 30, settings: settings)),
                       ["Xrap-", "pre-", "senta-", "zione", "lin-", "guag-", "gio", "silla-", "bazio-", "ne"])
        let exceptions = settings + #"\hyphenation{rappre-sentazione} "#
        XCTAssertEqual(lines(try page("X rappresentazione sillabazione", width: 34, settings: exceptions)),
                       ["X", "rappre-", "sentazione", "sillaba-", "zione"])
        XCTAssertEqual(lines(try page(body, width: 30, settings: settings + #"\language=23 "#)),
                       ["X", "rappresentazione", "linguaggio", "sillabazione"])
    }

    func testItalianHyphenationUsesScopedLowercaseCodes() throws {
        let settings = #"\pretolerance=-1\language=1\lefthyphenmin=2\righthyphenmin=2 "#
        let body = "X nell'attrezzatura dell'ufficio"
        XCTAssertEqual(lines(try page(body, width: 37, settings: settings + #"\lccode39=39 "#)),
                       ["Xnel-", "l’attrez-", "zatura", "dell’uffi-", "cio"])
        XCTAssertEqual(lines(try page(body, width: 37, settings: settings + #"{\lccode39=39 }"#)),
                       ["X", "nell’attrezzatura", "dell’ufficio"])
    }

    func testUpTeXHasAWiderReplacementCountThanPdfTeX() throws {
        let replacement = String(repeating: "b", count: 256)
        let source = #"\documentclass{baren}\begin{document}\setbox0=\hbox{A\discretionary{}{}{"#
            + replacement + #"}B}Z\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: .upTeX)
        XCTAssertEqual(document.pages.first?.runs.map(\.text), ["Z"])
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern))
    }

}
