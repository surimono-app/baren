import XCTest
@testable import BarenCore

final class PairedInsertionTests: XCTestCase {
    private func run(_ body: String, gap: String = "2pt", before: String = "",
                     after: String = "", extra: String = "") throws -> PageDocument {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=132pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \twocolumn\raggedbottom\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let source = #"""
        \documentclass{probe}\makeatletter
        \newinsert\credit \count\credit=1000 \dimen\credit=\maxdimen \skip\credit=6pt plus1pt minus2pt
        \newinsert\notice \count\notice=1000 \dimen\notice=\maxdimen \skip\notice=5pt plus2pt minus3pt
        \skip\footins=9pt plus4pt minus1pt
        \newif\ifpending
        \def\misplaced{\PackageWarningNoLine{probe}{Misplaced-\the\c@page}}
        \let\savedbuilder\@makecol
        \def\@makecol{%
          \ifvoid\credit\else
            \setbox\footins\vbox{\boxmaxdepth\@maxdepth
              \ifvoid\footins\else\unvbox\footins\fi\unvbox\credit}%
          \fi
          \ifvoid\notice\else
            \global\pendingfalse
            \#(extra)%
            \ifnum\c@page=\firstsheet\relax
              \if@firstcolumn\else\misplaced\fi
            \else\misplaced\fi
            \setbox\footins\vbox{\boxmaxdepth\@maxdepth
              \ifvoid\footins\else\unvbox\footins\fi
              \vskip \#(gap) \unvbox\notice}%
          \fi
          \savedbuilder}
        \def\look{\typeout{G=\number\pagegoal/\number\pageshrink}}
        \def\N{\insert\notice{\hbox{N}}\global\pendingtrue}
        \def\C{\insert\credit{\hbox{C}}}
        \def\F{\insert\footins{\hbox{F}}}
        \def\L#1{\noindent#1\strut\par}
        \begin{document}
        \#(before)
        \#(body)
        \def\firstsheet{1}
        \#(after)
        \L{B}\L{D}\newpage\L{R}\clearpage
        \typeout{\ifpending pending\else done\fi}
        \end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                                 fontProfile: .computerModern, engineProfile: .dvi)
    }

    // Reproduce the reference with latex or pdflatex by replacing
    // \documentclass{probe} in source with these two lines:
    // \documentclass[twocolumn]{article}
    // \textheight=132pt \raggedbottom \pagestyle{empty}
    // The probe supplies just the class definitions used by the tests.
    func testReservesInSourceOrderAndPaintsInBuilderOrder() throws {
        let result = try run(#"\N\look\C\look\F\look\L{A}"#)
        XCTAssertEqual(result.messages, ["G=7875244/196608", "G=7034200/327680", "G=5996548/393216", "done"])
        let page = try XCTUnwrap(result.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABDFCNR")
        XCTAssertEqual(page.runs.dropFirst(3).prefix(3).map(\.ySP), [15_833_254, 16_281_082, 16_859_982])
        XCTAssertEqual(page.rules.count, 1)
        let negative = try run(#"\N\C\F\L{A}"#, gap: "-1.5pt")
        XCTAssertEqual(negative.pages.first?.runs.dropFirst(3).prefix(3).map(\.ySP), [16_062_605, 16_510_433, 16_859_957])
    }

    func testJoinsEachClassOnceAndMovesDeferredWritesWithTheNotes() throws {
        let result = try run(#"\N\C\N\F\C\F\look\L{A}"#)
        XCTAssertEqual(result.messages, ["G=4653064/393216", "done"])
        XCTAssertEqual(result.pages.first?.runs.map(\.text).joined(), "ABDFFCCNNR")
        let writes = try run(#"""
        \insert\notice{\hbox{N}\write16{N}}
        \insert\credit{\hbox{C}\write16{C}}
        \insert\footins{\hbox{F}\write16{F}}\L{A}
        """#)
        XCTAssertEqual(writes.messages, ["F", "C", "N", "done"])
    }

    func testVoidBranchAndPlacementWarningsUseTheSelectedColumn() throws {
        let empty = try run(#"\global\pendingtrue\C\L{A}"#)
        XCTAssertEqual(empty.messages, ["pending"])
        XCTAssertEqual(empty.pages.first?.rules.count, 1)
        XCTAssertEqual(empty.pages.first?.runs.first(where: { $0.text == "C" })?.ySP, 16_859_872)
        let notice = try run(#"\insert\notice{}\look\F\look\L{A}"#)
        XCTAssertEqual(notice.messages, ["G=8323072/196608", "G=7285420/262144", "done"])
        let right = try run(#"\L{A}\newpage\N\L{Z}"#)
        let later = try run(#"\L{A}\clearpage\N\L{Z}"#)
        XCTAssertEqual(right.messages, ["\nPackage probe Warning: Misplaced-1.\n", "done"])
        XCTAssertEqual(later.messages, ["\nPackage probe Warning: Misplaced-2.\n", "done"])
    }

    func testUsesBuilderAtOutputTimeAndRetainsInsertionsAroundATopFloat() throws {
        let changed = #"""
        \def\@makecol{%
          \ifvoid\notice\else
            \global\pendingfalse
            \setbox\footins\vbox{\boxmaxdepth\@maxdepth
              \ifvoid\footins\else\unvbox\footins\fi\unvbox\notice}%
          \fi
          \ifvoid\credit\else
            \setbox\footins\vbox{\boxmaxdepth\@maxdepth
              \ifvoid\footins\else\unvbox\footins\fi\unvbox\credit}%
          \fi
          \savedbuilder}
        """#
        let late = try run(#"\C\N\L{A}"#, after: changed)
        XCTAssertEqual(late.pages.first?.runs.map(\.text).joined(), "ABDNCR")
        XCTAssertEqual(late.pages.first?.runs.dropFirst(3).prefix(2).map(\.ySP), [16_412_092, 16_859_920])
        XCTAssertEqual(late.messages, ["done"])
        let top = try run(#"\N\C\F\L{A}\begin{figure}[t]\noindent T\end{figure}"#)
        XCTAssertEqual(top.pages.first?.runs.map(\.text).joined(), "TABDFCNR")
        XCTAssertEqual(top.pages.first?.runs.dropFirst(4).prefix(3).map(\.ySP), [15_833_441, 16_281_269, 16_860_169])
        XCTAssertEqual(top.messages, ["done"])
    }

    func testCannotDropAnInsertionOrSkipAnUnmodeledAction() {
        for commands in [#"\let\@makecol\savedbuilder"#, #"\holdinginserts=1"#,
                         #"\setbox\notice=\vbox{}"#, #"\def\pendingfalse{}"#, #"\def\unvbox{}"#] {
            XCTAssertThrowsError(try run(#"\N\L{A}"#, after: commands), commands)
        }
        for command in [#"\count\notice=999"#, #"\holdinginserts=1"#, #"\everyvbox{\relax}"#] {
            XCTAssertThrowsError(try run(#"\N\L{A}"#, before: command), command)
        }
        for command in [#"\kern1pt"#, #"\ifvoid\notice\else\kern1pt\fi"#, #"\immediate\write16{hidden}"#] {
            XCTAssertThrowsError(try run(#"\N\L{A}"#, extra: command), command)
        }
        XCTAssertThrowsError(try run(#"\N\L{A}"#, gap: "2pt plus1pt"))
    }
}
