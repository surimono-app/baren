import XCTest
@testable import BarenCore

final class StoredBoxAndShapeTests: XCTestCase {
    func testRealSmallCapMetricsAndRestoration() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \def\sample#1{\setbox2=\hbox{#1}\message{\fontname\font=\number\wd2/\number\ht2/\number\dp2}}
        \sample{Mixed Case}
        {\scshape\sample{Mixed Case}\sample{MIXED CASE}\sample{mixed case}
          {\fontsize{9}{11}\selectfont\sample{Mixed Case}}
          {\fontsize{10.95}{13}\selectfont\sample{Mixed Case}}}
        \sample{Mixed Case}
        A{\scshape B{\upshape C}D}{\itshape E}F\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(doc.messages, [
            "cmr10=3353264/455111/0", "cmcsc10=3853128/447828/0", "cmcsc10=4659378/447828/0",
            "cmcsc10=3566597/336781/0", "cmcsc10 at 9.0pt=3467814/403045/0",
            "cmcsc10 at 10.95pt=4219173/490372/0", "cmr10=3353264/455111/0"
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABCDEF")
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "cmcsc10", "cmr10", "cmcsc10", "cmti10", "cmr10"])
    }

    func testNaturalPackedAndCopiedBoxesPreserveDimensionsAndLocalAssignments() throws {
        let source = #"""
        \documentclass{baren}
        \setbox0=\hbox to 25pt{A\hfil B}
        \setbox1=\copy0
        {\wd0=30pt \ht0=12pt \dp0=3pt}
        {\setbox0=\copy0 \wd0=9pt \message{LOCAL=\the\wd0}}
        \message{OUTER=\the\wd0/\the\ht0/\the\dp0}
        \message{COPY=\the\wd1}
        \def\mode{outside}\def\change{\def\mode{inside}}
        \afterassignment\change\setbox2=\hbox{\message{\mode}X}
        \message{\mode}
        \begin{document}\noindent\copy0\box0\copy0\copy2\message{VOID=\the\wd0}\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(doc.messages, ["LOCAL=9.0pt", "OUTER=30.0pt/12.0pt/3.0pt", "COPY=25.0pt",
                                      "inside", "outside", "VOID=0.0pt"])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABABX")
        XCTAssertEqual(runs[2].xSP - runs[0].xSP, 30 * 65536)
        XCTAssertEqual(runs[4].xSP - runs[0].xSP, 60 * 65536)
    }

    func testStoredWritesWaitForEachShipoutAndNeverRunInADiscardedBox() throws {
        let source = #"""
        \documentclass{baren}\begin{document}\newwrite\out\immediate\openout\out=data.txt
        \setbox0=\hbox{\write\out{page \thepage}X}
        \setbox1=\hbox{\copy0\copy0}
        \setbox2=\hbox{\write\out{discarded}}
        \noindent\copy1\newpage\noindent\box0\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.auxiliary.files["data.txt"], "page 1\npage 1\npage 2\n")
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["XX", "X"])
    }

    func testExpandedSpacesRawAuxPayloadAndParagraphHooks() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\def\blank{}\makeatother
        \begin{document}
        \everypar{\typeout{BEGIN}\everypar{}Prefix:}
        {\noindent\ignorespaces\blank\space A}\par
        B\par\makeatletter\newlabel{rawwidth}{17.78pt}
        \newlabel{onegroup}{{inside}}\newlabel{mixedfields}{{a}{b}tail}
        \dimen0=\csname r@rawwidth\endcsname\relax\message{WIDTH=\the\dimen0}
        \makeatother\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        // The first paragraph starts in a group. Its local hook clearing is
        // undone at group end, and the next paragraph consumes the hook again.
        XCTAssertEqual(doc.messages, ["BEGIN", "BEGIN", "WIDTH=17.78pt"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "Prefix:APrefix:B")
    }
}
