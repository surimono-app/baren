import XCTest
@testable import BarenCore

final class VerticalPenaltyTests: XCTestCase {
    // Read before entering the write expansion. A \write has an empty list.
    private func trace(_ body: String, _ expected: [Int], pages: Int = 1,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let cls = #"""
        \def\normalsize{\fontsize{10}{12}\selectfont}\normalsize\MakeRobust\normalsize
        \textwidth=345pt\textheight=550pt\topskip=10pt\maxdepth=5pt
        \onecolumn\pagestyle{empty}
        """#
        let source = #"""
        \documentclass{probe}
        \newcount\readpen
        \def\sample{\readpen=\lastpenalty\relax\typeout{PROBE=\the\readpen}}
        \begin{document}
        \#(body)
        \noindent Z
        \end{document}
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                                               fontProfile: .computerModern, engineProfile: profile).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PROBE=") },
                           expected.map { "PROBE=\($0)" }, "\(profile)", file: file, line: line)
            XCTAssertEqual(doc.pages.count, pages, "\(profile)", file: file, line: line)
        }
    }

    func testDiscardedTopAndUnchosenPenaltiesKeepTheirValue() throws {
        try trace(#"\penalty-77 \sample\vskip1pt \sample\penalty99999 \sample"#, [-77, 0, 99999])
        try trace(#"\noindent A\par\sample\penalty-307 \sample\penalty43\sample\hbox{B}\sample"#, [0, -307, 43, 0])
    }

    func testSelectedPenaltyIsReplacedBeforeReconsideration() throws {
        try trace(#"\noindent A\par\penalty-10000\sample\penalty-10004\sample"#, [10000, -10004], pages: 2)
        try trace(#"\noindent A\newpage\sample\newpage\sample"#, [10000, -10000], pages: 2)
        try trace(#"\noindent A\clearpage\sample\clearpage\sample"#, [10000, 10000], pages: 2)
    }

    func testPenaltyReconsideredAfterEarlierCutIsRewrittenOnlyWhenSelected() throws {
        try trace(#"\vbox to 545pt{}\hbox{B}\penalty-10000 \sample"#, [10000], pages: 3)
        try trace(#"\vbox to 545pt{}\hbox{B}\newpage\sample"#, [10000], pages: 3)
        try trace(#"\vbox to 545pt{}\hbox{B}\penalty-11 \sample"#, [-11], pages: 2)
        try trace(#"\vbox to 545pt{}\vskip20pt\penalty-10000 \sample"#, [-10000], pages: 2)
    }

    func testCustomOutputCannotReportAnUnmodeledPenalty() {
        XCTAssertThrowsError(try trace(#"\output={\shipout\box255}\noindent X\par\penalty18 \sample"#, [])) { error in
            XCTAssertTrue(String(describing: error).contains("Last penalty in the outer vertical page builder is unsupported"),
                          String(describing: error))
        }
    }

    func testVerticalAndInternalBoxListsRemainIndependent() throws {
        try trace(#"""
        \penalty333 \setbox0=\vbox{\hbox{K}\penalty4\sample\prevdepth=1pt \sample}
        \sample\box0\sample
        """#, [4, 4, 333, 0])
    }

    func testMigratedAdjustmentsAndOtherContributionsReplaceTheTail() throws {
        try trace(#"\noindent A\vadjust{\penalty44}\vadjust{\penalty55}\par\sample\penalty0 \sample"#, [55, 0])
        try trace(#"\penalty22\mark{m}\sample\penalty15\kern3pt \sample"#, [0, 0])
        try trace(#"\penalty200 \write-1{later}\sample\penalty-40\immediate\write-1{now}\sample"#, [0, -40])
    }

    func testUnexpandedAliasAndWriteDoNotReplaceThePageTail() throws {
        try trace(#"""
        \let\savedpen\lastpenalty\hbox{A}\penalty-41
        \edef\before{\number\savedpen}\typeout{PROBE=\number\lastpenalty}\sample
        \penalty24\sample\typeout{PROBE=\before}
        """#, [0, -41, 24, -41])
    }
}
