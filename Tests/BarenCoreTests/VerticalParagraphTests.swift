import XCTest
@testable import BarenCore

final class VerticalParagraphTests: XCTestCase {
    func testStarredVerticalSkipKeepsItsPrecedingBoxAtThePageBoundary() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\setlength{\textheight}{24pt}
        \begin{document}\baselineskip=12pt
        \hbox{A}\vspace*{10pt}\hbox{B}
        \end{document}
        """#
        let paper = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                      fontProfile: .computerModern)
        let page = try XCTUnwrap(paper.pages.first { $0.runs.contains { $0.text == "A" } })
        let first = try XCTUnwrap(page.runs.first { $0.text == "A" })
        let second = try XCTUnwrap(page.runs.first { $0.text == "B" })
        XCTAssertEqual(second.ySP - first.ySP, 22 * 65536)
    }

    func testAdjacentMinipagesKeepTheOuterLineOpenWhileSettingTheirWidths() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \noindent\begin{minipage}[t]{90pt}A\end{minipage}\hfill
        \begin{minipage}[t]{90pt}B\end{minipage}
        \end{document}
        """#
        let paper = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                      fontProfile: .computerModern)
        let runs = paper.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first { $0.text == "A" })
        let second = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(first.ySP, second.ySP)
        XCTAssertEqual(second.xSP - first.xSP, 210 * 65536)
    }

    func testPackedParagraphDimensionsAndUnboxingAgainstUpLaTeX() throws {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \hsize=345pt \baselineskip=12pt \parskip=0pt \parindent=15pt
        \long\def\sample#1{\setbox2=\vbox{#1}\message{\number\wd2/\number\ht2/\number\dp2}}
        \sample{\noindent Xy}
        \sample{\hsize=30pt\noindent Test word test}
        \sample{\noindent A\par\noindent B}
        \sample{\noindent X\vbox{\noindent Y}\par}
        \setbox0=\vbox{\noindent g}\sample{\vskip4pt\unvbox0}
        \sample{\prevdepth=0pt\hbox{B}}
        \noindent\copy2\end{document}
        """#
        let paper = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        XCTAssertEqual(paper.messages.prefix(6), [
            "22609920/447828/127431", "1966080/1241543/0", "22609920/1234260/0",
            "22609920/447828/0", "22609920/544312/127431", "464215/786432/0"
        ])
    }

    func testLastBoxDistinguishesZeroWidthIndentFromNoIndent() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \parindent=0pt
        \everypar{{\setbox0=\lastbox\ifvoid0\message{void}\else\message{indent=\number\wd0}\fi}}
        First\par\noindent Second\par
        \parindent=-2pt Third\end{document}
        """#
        let paper = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(paper.messages, ["indent=0", "void", "indent=-131072"])
    }

    func testWritesInsideCopiedLineBoxesWaitForShipout() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \newwrite\out\immediate\openout\out=proof.txt
        \setbox0=\vbox{\noindent A\write\out{on page \thepage}\par}
        \setbox1=\vbox{\noindent B\write\out{discarded}\par}
        \noindent\copy0\newpage\noindent\box0\end{document}
        """#
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.auxiliary.files["proof.txt"], "on page 1\non page 2\n")
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["A", "A"])
    }

    func testParagraphCapturePreservesFontUntilTheRealGroupEnds() throws {
        let cases = [
            (#"\textbf{A}\par B\par C\bfseries D\par E"#, "cmbx10"),
            (#"{\fontsize{12pt}{14pt}\selectfont A}\par B\par C\fontsize{12pt}{14pt}\selectfont D\par E"#, "cmr12")
        ]
        for (body, changed) in cases {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \setbox0=\vbox{\hsize=105pt \baselineskip=12pt \#(body)\par}
            \noindent\box0 F
            \end{document}
            """#
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                             fontProfile: .computerModern)
            let runs = document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "ABCDEF")
            XCTAssertEqual(runs.map(\.texFont), [changed, "cmr10", "cmr10", changed, changed, "cmr10"])
            let d = try XCTUnwrap(runs.first { $0.text == "D" })
            let e = try XCTUnwrap(runs.first { $0.text == "E" })
            XCTAssertEqual(e.ySP - d.ySP, changed == "cmr12" ? 917_504 : 786_432)
        }
    }
}
