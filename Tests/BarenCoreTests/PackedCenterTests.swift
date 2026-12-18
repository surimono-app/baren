import Foundation
import XCTest
@testable import BarenCore

final class PackedCenterTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/box-center")
    }

    private func evaluate(_ source: String) throws -> CompilationOutput {
        // Match article's initial list and paragraph values. The separate
        // comparison tool uses the unchanged original article.cls and DVI.
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10}{12}\selectfont}\normalsize
        \topsep=8pt plus2pt minus4pt\partopsep=2pt plus1pt minus1pt
        \parskip=0pt plus1pt\parindent=15pt\hsize=345pt\linewidth=345pt
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern)
    }

    func testCenteringCopiesTheCurrentFlushGlueBeforeTheClassRestoresIt() throws {
        // With finite stretch the spaces between the three words participate
        // in justification. With fil stretch only the two margins stretch.
        for (setup, stretch, shift) in [
            (#"\@flushglue=0pt plus .3\hsize\relax"#, 6_783_045, 145_662),
            (#"\skip47=0pt plus 120pt\skipdef\@flushglue=47 "#, 7_864_320, 125_909),
            (#"\def\@flushglue{0pt plus 120pt\relax}"#, 7_864_320, 125_909)
        ] {
            let output = try evaluate(#"""
            \documentclass{article}\makeatletter\pagestyle{empty}\textwidth=345pt
            \begin{document}
            {\centering Steel wheel set\par}
            {\#(setup)\centering\def\@flushglue{0pt plus 1fil}%
             \typeout{PFX:\number\gluestretch\leftskip/\number\gluestretch\rightskip}%
             Steel wheel set\par}
            \setbox4\vbox{\#(setup)\centering Steel wheel set\par}\box4
            {\centering Steel wheel set\par}
            \end{document}
            """#)
            XCTAssertEqual(output.document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:\(stretch)/\(stretch)"], setup)
            let x = output.document.pages.flatMap(\.runs).filter { $0.text.hasPrefix("S") }.map(\.xSP)
            let origin = try XCTUnwrap(x.first)
            XCTAssertEqual(x.map { origin - $0 }, [0, Int64(shift), Int64(shift), 0], setup)
        }
    }

    func testCenterUsesLivePenaltiesOnBothSidesOfTheList() throws {
        for (start, end, expected) in [(-10000, 0, ["A", "BC"]), (0, -10000, ["AB", "C"]),
                                       (-10000, -10000, ["A", "B", "C"]), (0, 0, ["ABC"])] {
            let output = try evaluate(#"""
            \documentclass{article}\pagestyle{empty}
            \makeatletter\@beginparpenalty=\#(start)\relax\@endparpenalty=0\makeatother
            \begin{document}
            \noindent A\par
            \begin{center}B\makeatletter\@endparpenalty=\#(end)\relax\makeatother\end{center}
            \noindent C
            \end{document}
            """#)
            XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, expected)
        }
    }

    func testCenterEntryAtTheTopCannotShipAnEmptyPage() throws {
        let output = try evaluate(#"""
        \documentclass{article}\pagestyle{empty}
        \makeatletter\@beginparpenalty=-10000\relax\makeatother
        \begin{document}\begin{center}B\end{center}\noindent C\end{document}
        """#)
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["BC"])
    }

    func testStoredDimensionsMatchFrozenOriginalLaTeX() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where !name.contains("/") {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let actual = try evaluate(source)
            XCTAssertEqual(actual.document.messages.filter { $0.hasPrefix("BAREN-") },
                           cases[name]?["trace"] as? [String], name)
        }
    }

    func testCopyReusesCenteredMaterialAndTakingBoxVoidsRegister() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("reuse.tex"), encoding: .utf8)
        let document = try evaluate(source).document
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "Reusable.Reusable.Reusable.")
        XCTAssertEqual(document.messages.last, "BAREN-CONSUMED=0/0/0")
    }

    func testOuterCenterRemovesIndentOnlyForAnImmediateContinuation() throws {
        for (prefix, delta) in [("", 15), (#"\indent "#, 15), (#"\noindent "#, 15),
                                (#"\par "#, 0), ("\n\n", 0), (#"\relax\par "#, 0)] {
            let output = try evaluate(#"""
            \documentclass{article}\pagestyle{empty}\begin{document}
            A\par\begin{center}B\end{center}\#(prefix)C\par D\end{document}
            """#)
            let runs = output.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "ABCD", prefix)
            let indentedX = try XCTUnwrap(runs.first?.xSP)
            XCTAssertEqual(runs.first { $0.text == "C" }?.xSP, indentedX - Int64(delta) * 65536, prefix)
            XCTAssertEqual(runs.last?.xSP, indentedX, prefix)
        }
    }

    func testDirectAndEmptyCenterBoundaries() throws {
        let paired = try evaluate(#"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        A\par\center B\endcenter\newpage C\end{document}
        """#)
        XCTAssertEqual(paired.document.pages.map { $0.runs.map(\.text).joined() }, ["AB", "C"])
        let empty = try evaluate(#"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        A\par\begin{center}\end{center}B\par C\end{document}
        """#)
        XCTAssertEqual(empty.document.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
        for body in [#"\end{center}"#, #"\hbox{\begin{center}A\end{center}}"#] {
            XCTAssertThrowsError(try evaluate(#"""
            \documentclass{article}\pagestyle{empty}\begin{document}
            \#(body)\end{document}
            """#), body)
        }
    }

    func testCenterContinuationSurvivesNestedGroups() throws {
        for group in [#"{\begin{center}B\end{center}}"#,
                      #"\begingroup\begin{center}B\end{center}\endgroup "#] {
            let output = try evaluate(#"""
            \documentclass{article}\pagestyle{empty}\begin{document}
            A\par\#(group)C\par D\end{document}
            """#)
            let runs = output.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "ABCD", group)
            let indentedX = try XCTUnwrap(runs.first?.xSP)
            XCTAssertEqual(runs.first { $0.text == "C" }?.xSP, indentedX - 15 * 65536, group)
            XCTAssertEqual(runs.last?.xSP, indentedX, group)
        }
    }

    func testCenterReplacesOuterEveryParAndRestoresClubPenalty() throws {
        let output = try evaluate(#"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        A\par\clubpenalty=123\everypar{J}
        \begin{center}B\the\clubpenalty\end{center}C\the\clubpenalty\par D\the\clubpenalty
        \end{document}
        """#)
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "AB150C123D150")
    }

    func testPageBreakConsumesPendingCenterContinuation() throws {
        for command in [#"\newpage"#, #"\clearpage"#, #"\cleardoublepage"#] {
            let output = try evaluate(#"""
            \documentclass{article}\pagestyle{empty}\begin{document}
            A\par\begin{center}B\end{center}\#(command) C\par D\end{document}
            """#)
            let pages = output.document.pages
            XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, ["AB", "CD"], command)
            let indent = try XCTUnwrap(pages.first?.runs.first?.xSP)
            XCTAssertEqual(pages.last?.runs.first?.xSP, indent, command)
            XCTAssertEqual(pages.last?.runs.last?.xSP, indent, command)
        }
    }

    func testPackedCenterDoesNotChangeFollowingParagraphIndent() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \hsize=100pt\parindent=15pt
        A\par
        \setbox0=\vbox{\hsize=60pt\begin{center}B\end{center}}
        C\par\end{document}
        """#
        let document = try evaluate(source).document
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AC")
        XCTAssertEqual(runs.first?.xSP, runs.last?.xSP)
    }

    func testUnsupportedMaterialAndGlobalDefinitionsRemainDiagnostics() throws {
        for (name, diagnostic) in [
            ("negative/unsupported-special.tex", "Unsupported material in a packed vbox: \\special"),
            ("negative/globaldefs.tex", "Nonzero globaldefs is unsupported")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(name): \(error)")
            }
        }
    }
}
