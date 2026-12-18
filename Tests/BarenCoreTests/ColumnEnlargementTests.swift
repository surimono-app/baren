import XCTest
@testable import BarenCore

final class ColumnEnlargementTests: XCTestCase {
    private func compile(_ first: String, height: Int = 78, twoColumns: Bool = false) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\makeatletter
        \def\lineof#1{\noindent#1\strut\par}
        \def\goal{\typeout{G=\number\pagegoal/\number\vsize/\number\@colroom/\number\@colht}}
        \begin{document}
        \#(first)
        \goal
        \lineof{B}\lineof{C}\lineof{D}\lineof{E}\lineof{F}\lineof{G}
        \lineof{H}\lineof{I}\lineof{J}\lineof{K}
        \newpage\lineof{L}\goal\lineof{M}
        \end{document}
        """#
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=\#(height)pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \#(twoColumns ? #"\twocolumn"# : #"\onecolumn"#)\raggedbottom\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                                 fontProfile: .computerModern, engineProfile: .dvi)
    }

    private func text(_ document: PageDocument) -> [String] {
        document.pages.map { $0.runs.map(\.text).joined() }
    }

    // Reference breaks and page registers from LaTeX article, 10pt.
    func testOnlyTheCurrentBreakGoalAndInnerBoxGrow() throws {
        let doc = try compile(#"\lineof{A}\enlargethispage{12pt}"#)
        XCTAssertEqual(text(doc), ["ABCDEFG", "HIJK", "LM"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("G=") }, [
            "G=5898240/5111808/5111808/5111808", "G=5111808/5111808/5111808/5111808"
        ])
        let shorter = try compile(#"\lineof{A}\enlargethispage{-11pt}"#)
        XCTAssertEqual(text(shorter), ["ABCDE", "FGHIJK", "LM"])
        let combined = try compile(#"\lineof{A}\enlargethispage{12.375pt}\enlargethispage{-6pt}"#)
        XCTAssertTrue(combined.messages.contains("G=5529600/5111808/5111808/5111808"))
        XCTAssertEqual(text(combined), text(doc))
    }

    func testHorizontalMigrationAndColumnPairing() throws {
        let inline = try compile(#"\noindent A \enlargethispage{2\baselineskip} X\par"#)
        XCTAssertEqual(text(inline), ["AXBCDEFGH", "IJK", "LM"])
        let second = try compile(#"\lineof{A}\newpage\lineof{P}\enlargethispage{18pt}"#, twoColumns: true)
        XCTAssertEqual(text(second), ["APBCDEFGH", "IJKLM"])
    }

    func testEarlierCutMovesTheUnselectedInsertionWithItsLine() throws {
        let doc = try compile(#"\lineof{A}\vskip0pt\lineof{P}\vskip0pt\lineof{Q}\enlargethispage{-16pt}"#, height: 42)
        XCTAssertEqual(text(doc), ["AP", "QB", "CDE", "FGH", "IJK", "LM"])
        let pair = try compile(#"""
        \lineof{A}\enlargethispage{7pt}\lineof{P}\lineof{Q}\lineof{R}\lineof{S}\lineof{U}\enlargethispage{-32pt}
        """#)
        XCTAssertEqual(text(pair), ["APQRS", "UBCD", "EFGHIJ", "K", "LM"])
    }

    func testLeadingInsertionFreezesGoalUntilClearPage() throws {
        let zero = try compile(#"\enlargethispage{0pt}\goal\lineof{A}"#)
        XCTAssertEqual(zero.messages.first { $0.hasPrefix("G=") }, "G=5111808/5111808/5111808/5111808")
        XCTAssertEqual(text(try compile(#"\enlargethispage{17pt}\newpage\lineof{A}"#)), ["ABCDEFGH", "IJK", "LM"])
        XCTAssertEqual(text(try compile(#"\enlargethispage{10pt}\clearpage\lineof{A}"#)), text(zero))
    }

    func testFloatAdmissionUsesTheEnlargedRoomBeforePlacement() throws {
        let body = #"\lineof{R}\lineof{R}\lineof{R}\lineof{R}\lineof{R}"#
        let enlarged = try compile(#"\lineof{A}\enlargethispage{24pt}"# + body
            + #"\begin{figure}[b]\noindent Notice\end{figure}"#, height: 98)
        XCTAssertEqual(text(enlarged), ["ARRRRRBNotice", "CDEFGHIJ", "K", "LM"])
        let tight = try compile(#"\lineof{A}\enlargethispage{-14pt}"# + body
            + #"\begin{figure}[h]\noindent Notice\end{figure}"#, height: 98)
        XCTAssertEqual(text(tight), ["ARRRRRB", "NoticeCDEFGH", "IJK", "LM"])
    }

    func testFurtherEnlargementAfterSplitCannotChangeTheCurrentPage() {
        XCTAssertThrowsError(try compile(#"\lineof{A}\enlargethispage{-70pt}\enlargethispage{60pt}"#)) {
            XCTAssertTrue(String(describing: $0).contains("after a split insertion"), "\($0)")
        }
    }

    func testCarriedInsertionRechecksItsSplitAgainstTheNewRoom() throws {
        let point = SourcePoint(file: "column", line: 1, column: 1)
        var old = ColumnEnlargement()
        try old.add(-16, to: 42, available: 4, at: point)
        let cut = PageCut(boxes: 2)
        let carried = ColumnEnlargement.Request(amount: -16, boxes: 3, notes: 0,
                                                spacing: 0, shrink: 0, source: point).after(cut)
        XCTAssertEqual(carried.boxes, 1)
        let score = { (room: Int64) throws -> Int64 in
            var live = ColumnEnlargement()
            try live.add(carried.amount, to: 42, available: room, at: point)
            let metrics = PageBreakMetrics(goal: 26, origin: 0, maxDepth: 0, shrinkAdjustment: 0,
                                           footnoteReserve: 0, enlargement: live)
            let selected = PageBreakPoint(cut: PageCut(enlargement: old.after(cut.enlargement)), penalty: 0,
                                          trailingWidth: 26)
            return metrics.score(selected, boxes: [], footnotes: [])
        }
        XCTAssertEqual(try score(25), 0)
        XCTAssertEqual(try score(14), -10_000)
    }

    func testUnsupportedInsertionContentsAndRegisterChangesStop() {
        for source in [#"\enlargethispage*{4pt}"#, #"\enlargethispage{8400pt}"#,
                       #"\count\@kludgeins=500 \enlargethispage{4pt}"#,
                       #"\skip\@kludgeins=2pt \enlargethispage{4pt}"#,
                       #"\insert\@kludgeins{\vskip-4pt\hbox{missing}}"#,
                       #"\holdinginserts=1 \enlargethispage{4pt}"#] {
            XCTAssertThrowsError(try compile(source), source)
        }
    }
}
