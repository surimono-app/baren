import XCTest
@testable import BarenCore

final class ColumnBalanceTests: XCTestCase {
    func testBalancingRejectsInfiniteShrinkBeforeMeasuringTheColumn() throws {
        let settings = ColumnBalanceSettings(goal: 1000, topSkip: TeXGlue(), baseline: 10, splitMaxDepth: 0)
        let glue = TeXGlue(shrink: .init(amountSP: 65_536, order: 1))
        XCTAssertThrowsError(try BalancedColumnSplit.select([.box(height: 12, depth: 0), .glue(glue)],
                                                          settings: settings)) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage"), "\($0)")
        }
    }

    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=469pt\textheight=550pt\oddsidemargin=0pt\evensidemargin=0pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
    \newenvironment{figure}{\@float{figure}}{\end@float}
    \newenvironment{figure*}{\@dblfloat{figure}}{\end@dblfloat}
    \twocolumn\flushbottom\pagestyle{empty}
    """#

    // Exercise the dispatch without requiring a locally installed package.
    private func input(_ body: String, setup: String = "") -> [String: String] {
        let source = #"""
        \documentclass{probe}\makeatletter
        \newif\if@BAlanceone\newdimen\oldvsize
        \def\@BAdblcol{\#(ColumnBalanceOutput.dispatch)}
        \def\@BAlancecol{\#(ColumnBalanceOutput.split)}
        \let\@@utputdblcol\@outputdblcol
        \def\balance{\global\let\@outputdblcol\@BAdblcol}
        \def\nobalance{\global\let\@outputdblcol\@@utputdblcol}
        \#(setup)
        \begin{document}
        \balance
        \#(body)
        \end{document}
        """#
        return ["main.tex": source, "probe.cls": initial]
    }

    private func lines(_ text: String) -> String {
        text.map { "\\noindent \($0)p\\par " }.joined()
    }

    func testOddAndEvenLineCountsUseFreshRightTopskipAndOnePhysicalWrite() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for text in ["AB", "ABC", "ABCD", "ABCDEFG"] {
                let doc = try Baren.compile(entry: "main.tex", files: input(
                    lines(text) + #"\write16{SEEN=\thepage/\the\oldvsize/\if@firstcolumn L\else R\fi}"#),
                    fontProfile: .computerModern, engineProfile: profile)
                XCTAssertEqual(doc.pages.count, 1)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SEEN=") }, ["SEEN=1/550.0pt/L"])
                let runs = try XCTUnwrap(doc.pages.first).runs
                XCTAssertEqual(runs.map(\.text).joined(), text.map { "\($0)p" }.joined())
                let count = (text.count + 1) / 2
                for (i, c) in text.enumerated() {
                    let run = try XCTUnwrap(runs.first { $0.text.first == c })
                    XCTAssertEqual(run.xSP, i < count ? 4_736_287 : 20_432_159)
                    XCTAssertEqual(run.ySP, 8_865_055 + Int64(i % count) * 786_432)
                }
            }
        }
    }

    func testNewpageCompletesBothHalvesAndReplayKeepsTheDivider() throws {
        let files = input(lines("ABCD") + #"\newpage\typeout{NEXT=\thepage}"# + lines("EFG"),
                          setup: #"\columnseprule=.5pt"#)
        var result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: .dvi)
        XCTAssertEqual(result.pageOutput.balances.keys.sorted(), [0, 1])
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .bundled, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NEXT=") }, ["NEXT=2"])
        XCTAssertEqual(doc.pages.map { $0.rules.map(\.heightSP) }, [[22 * 65536], [22 * 65536]])
        var replay = try ParagraphLayout.start(profile: .bundled)
        let pages = try replay.build(result).pages
        XCTAssertEqual(pages.map { $0.runs.map(\.xSP) }, doc.pages.map { $0.runs.map(\.xSP) })
        XCTAssertEqual(pages.map { $0.runs.map(\.ySP) }, doc.pages.map { $0.runs.map(\.ySP) })
        XCTAssertEqual(pages.map { $0.rules.map(\.heightSP) }, doc.pages.map { $0.rules.map(\.heightSP) })
        result.events.removeLast()
        var edited = try ParagraphLayout.start(profile: .bundled)
        XCTAssertThrowsError(try edited.build(result))
    }

    func testLateTopskipAndSecondOutputDimensionsAreLiveAtShipout() throws {
        let setup = #"\AddToHook{shipout/before}{\typeout{GOAL=\the\pagegoal/\the\vsize/\the\@colht}}"#
        let doc = try Baren.compile(entry: "main.tex",
            files: input(lines("A") + #"\topskip=15pt "# + lines("BCD") + #"\clearpage"#, setup: setup),
            fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.runs.first?.ySP, 9_192_735)
        XCTAssertEqual(page.runs.first { $0.text.first == "C" }?.ySP, 9_192_735)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("GOAL=") }, ["GOAL=1100.0pt/1100.0pt/550.0pt"])
    }

    func testUnbalancedPageRestoresOriginalPairAndNextPairCanBalanceAgain() throws {
        let doc = try Baren.compile(entry: "main.tex", files: input(
            #"\nobalance "# + lines("AB") + #"\clearpage\balance "# + lines("CD")),
            fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ApBp", "CpDp"])
        let starts = doc.pages.map { $0.runs.filter { $0.text.first != "p" }.map(\.xSP) }
        XCTAssertEqual(starts, [[4_736_287, 4_736_287], [4_736_287, 20_432_159]])
    }

    func testFullWidthHeadingOffsetsBothHalvesAndDivider() throws {
        let body = #"\twocolumn[\rule{1pt}{40pt}]"# + lines("ABCD") + #"\clearpage"#
        let doc = try Baren.compile(entry: "main.tex", files: input(body, setup: #"\columnseprule=.5pt"#),
                                    fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(doc.pages.first)
        // LaTeX article, twocolumn + balance, 40pt heading at the text origin.
        XCTAssertEqual(page.rules.map { [$0.xSP, $0.ySP, $0.widthSP, $0.heightSP] },
                       [[4_736_287, 8_209_695, 65_536, 2_621_440], [20_088_095, 10_831_135, 32_768, 1_441_792]])
        XCTAssertEqual(page.runs.filter { $0.text.first != "p" }.map(\.ySP),
                       [11_486_495, 12_272_927, 11_486_495, 12_272_927])
    }

    func testHereFloatMovesWithWriteAndColumnRuleIsBetweenTheHalves() throws {
        let colored = #"""
        \columnseprule=.5pt
        \protected\def\normalcolor{\let\current@color\default@color\set@color}
        \def\set@color{\special{color push \current@color}\aftergroup\reset@color}
        \def\reset@color{\special{color pop}}
        \def\default@color{rgb 1 0 0}
        """#
        try checkColumnRule(setup: #"\columnseprule=.5pt"#, ink: nil)
        // balance uses a bare rule, so it inherits the left column's ink.
        try checkColumnRule(setup: colored, ink: nil)
        for width in ["0pt", ".5pt"] {
            let body = #"""
            \noindent\special{color push rgb 0 0 1}Ap\par\noindent Bp\par
            \noindent\special{ps: 1 0 0 setrgbcolor}Gp\par\noindent Hp\special{color pop}\par
            """#
            let files = input(body, setup: colored + #"\columnseprule=\#(width) "#)
            let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
            let page = try XCTUnwrap(doc.pages.first)
            let right = try XCTUnwrap(page.runs.first { $0.text.first == "G" })
            XCTAssertEqual(right.xSP, 20_432_159)
            XCTAssertEqual(right.fillRGB, 0xff0000)
            XCTAssertEqual(page.rules.map(\.fillRGB), width == "0pt" ? [] : [255])
        }
    }

    private func checkColumnRule(setup: String, ink: Int?) throws {
        let figure = #"\begin{figure}[h]\rule{8pt}{30pt}\write16{FIG=\thepage}\end{figure}"#
        let files = input(lines("ABCDEF") + figure + lines("G") + #"\clearpage"#, setup: setup)
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern, engineProfile: .dvi)
        let page = try XCTUnwrap(doc.pages.first)
        let divider = try XCTUnwrap(page.rules.firstIndex { $0.widthSP == 32_768 })
        let graphic = try XCTUnwrap(page.rules.firstIndex { $0.widthSP == 8 * 65_536 })
        XCTAssertGreaterThan(page.rules[graphic].xSP, page.rules[divider].xSP)
        let order = try XCTUnwrap(page.paintOrder)
        let i = try XCTUnwrap(order.firstIndex { $0.kind == "rule" && $0.index == divider })
        let j = try XCTUnwrap(order.firstIndex { $0.kind == "rule" && $0.index == graphic })
        XCTAssertLessThan(i, j)
        XCTAssertEqual(page.rules[divider].fillRGB, ink)
        XCTAssertNil(page.rules[graphic].fillRGB)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FIG=") }, ["FIG=1"])
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files, engineProfile: .dvi)
        var replay = try ParagraphLayout.start(profile: .computerModern)
        let copy = try XCTUnwrap(replay.build(result).pages.first)
        XCTAssertEqual(copy.rules.map(\.fillRGB), page.rules.map(\.fillRGB))
        XCTAssertEqual(copy.runs.map { [$0.xSP, $0.ySP] }, page.runs.map { [$0.xSP, $0.ySP] })
        XCTAssertEqual(copy.rules.map { [$0.xSP, $0.ySP] }, page.rules.map { [$0.xSP, $0.ySP] })
        XCTAssertEqual(copy.paintOrder, page.paintOrder)
    }

    func testPendingAndSpanningFloatsCannotDisappearInTheSplit() throws {
        for contents in [#"\begin{figure}[t]X\end{figure}"#, #"\begin{figure}[b]X\end{figure}"#,
                         #"\begin{figure*}[t]X\end{figure*}"#,
                         #"\nobalance A\begin{figure*}[t]X\end{figure*}\newpage B\newpage\balance "#] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input(contents + lines("ABCD")),
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Column balancing requires"), String(describing: $0))
            }
        }
    }

    func testChangedHelpersAndUnsupportedMaterialFailBeforeShipping() throws {
        for extra in [#"\def\@BAlancecol{X}"#, #"\def\@BAdblcol{X}\balance"#, #"\def\vsplit{Y}"#,
                      #"\def\@BAlanceonetrue{X}"#, #"\def\oldvsize{X}"#, #"\def\@outputdblcol{X}"#] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input(extra + lines("ABCD")),
                                                    fontProfile: .computerModern, engineProfile: .dvi), extra) {
                XCTAssertTrue(String(describing: $0).contains("column"), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input(lines("AB") + #"\penalty-10000 "#),
                                               fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("forced final break"), String(describing: $0))
        }
    }
}
