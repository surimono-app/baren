import XCTest
@testable import BarenCore

final class PackedParagraphSpaceTests: XCTestCase {
    private func positions(_ body: String, builtin: Bool = false,
                           axis: KeyPath<GlyphRun, Int64> = \.ySP) throws -> [String: Int64] {
        let source = #"""
        \documentclass{\#(builtin ? "baren" : "probe")}\pagestyle{empty}
        \begin{document}
        \setbox0=\vtop{\hsize68pt\baselineskip12pt\parskip0pt\relax
          \noindent \#(body)\par\hbox{B}}
        \noindent X\copy0 Y\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first { $0.text == "X" })
        var result: [String: Int64] = [:]
        for run in runs { result[run.text] = run[keyPath: axis] - first[keyPath: axis] }
        return result
    }

    func testControlSpaceStartsARealParagraphInVerticalBoxes() throws {
        // Original latex with 12pt indentation, 4pt paragraph glue and 12pt baselines.
        let samples: [(String, String, String, Int64?)] = [
            (#"\ A B"#, "447828/0/1", "AB", nil),
            (#"\ \\Notice"#, "786432/0/1", "Notice", nil),
            (#"\noindent P\par\myspace{}\\Notice"#, "2282836/0/2", "PNotice", 1835008),
            (#"\noindent P\par\ \par\noindent N"#, "2544980/0/3", "PN", 2097152),
            (#"\mymacro{}\ \ifhmode H\else V\fi X"#, "447828/0/1", "HX", nil)
        ]
        for (body, dimensions, letters, distance) in samples {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \newcount\called
            \let\myspace\ %
            \def\mymacro{\ }
            \begin{document}
            \setbox1=\vbox{\hsize=240pt\parskip=4pt\parindent=12pt
              \everypar{\global\advance\called1\relax}\#(body)\par}
            \typeout{\number\ht1/\number\dp1/\the\called}
            \noindent\box1\par\end{document}
            """#
            let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
            let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
            XCTAssertEqual(doc.messages, [dimensions], body)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), letters, body)
            if let distance {
                let first = try XCTUnwrap(runs.first)
                let next = try XCTUnwrap(runs.dropFirst().first)
                XCTAssertEqual(next.ySP - first.ySP, distance, body)
            }
        }
    }

    func testControlSpaceRetainsItsWidthWithoutAHookOrIndent() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\makeatletter
        \let\blank= \@sptoken
        \let\myspace\ %
        \begin{document}
        \setbox1=\vbox{\hsize=240pt\parindent=0pt
          \ A\par\@sptoken\noindent B\par\blank\noindent C\par\myspace D\par}
        \noindent\box1\par\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text), ["A", "B", "C", "D"])
        let x = try XCTUnwrap(runs.first { $0.text == "B" }?.xSP)
        XCTAssertEqual(runs.map { $0.xSP - x }, [218453, 0, 0, 218453])
    }

    func testEndOfLineAndConsecutiveSpacesRemainWithTheParagraph() throws {
        for builtin in [false, true] {
            for body in [#"g\vspace{3pt}"# + "\n", #"g\vspace*{3pt} "#,
                         #"g\vspace{1pt}\vspace*{2pt}"#, #"g\vspace*{1pt}\vspace{2pt}"#] {
                let p = try positions(body, builtin: builtin)
                XCTAssertEqual(p["g"], 0, body)
                XCTAssertEqual(p["B"], 983_040, body)
            }
        }
    }

    func testSpaceFollowsItsLineAndKeepsAdjustmentOrder() throws {
        for builtin in [false, true] {
            for space in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#, #"\vspace{1pt}\vspace*{2pt}"#] {
                let inside = try positions("g" + space + "a", builtin: builtin)
                XCTAssertEqual(inside["a"], 0)
                XCTAssertEqual(inside["B"], 983_040)
                let next = try positions("g" + space + #"\hfil\break a"#, builtin: builtin)
                XCTAssertEqual(next["a"], 983_040)
                XCTAssertEqual(next["B"], 1_769_472)
                let more = try positions("g" + space + #"\vadjust{\hbox{Z}}a"#, builtin: builtin)
                XCTAssertEqual(more["Z"], 771_867)
                XCTAssertEqual(more["B"], 1_430_868)
            }
        }
    }

    func testSpaceFactorAndExistingSpaceSurviveTheAdjustment() throws {
        for builtin in [false, true] {
            for space in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#] {
                for (start, expected) in [("g ", "g a"), ("g", "g a"), ("g.", "g. a")] {
                    let actual = try positions(start + space + " a", builtin: builtin, axis: \.xSP)
                    let control = try positions(expected, builtin: builtin, axis: \.xSP)
                    XCTAssertEqual(try XCTUnwrap(actual["a"]), try XCTUnwrap(control["a"]))
                }
            }
        }
    }

    func testMathBoxesEnterTheirOwnUnrestrictedParagraph() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            for material in [#"$\vtop{\hsize68pt\noindent g\vspace{3pt}\par\hbox{B}}$"#,
                             #"$\hbox{\vtop{\hsize68pt\noindent g\vspace*{3pt}\par\hbox{B}}}$"#] {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}\begin{document}
                \baselineskip=12pt\relax\noindent Q\#(material)Y\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let first = try XCTUnwrap(runs.first { $0.text == "g" })
                let next = try XCTUnwrap(runs.first { $0.text == "B" })
                XCTAssertEqual(next.ySP - first.ySP, 983_040)
            }
        }
    }

    func testNestedParagraphKeepsTheAdjustmentInsideTheFormulaBox() throws {
        let actual = try positions(#"A$\vtop{\hsize30pt\noindent g\vspace{3pt}\par\hbox{C}}$D"#)
        XCTAssertEqual(actual["g"], 0)
        XCTAssertEqual(actual["C"], 983_040)
        XCTAssertEqual(actual["D"], 0)
        XCTAssertEqual(actual["B"], 1_496_404)
    }

    func testRestrictedHorizontalAndMathListsStillRejectAdjustments() {
        for (body, reason) in [
            (#"A\hbox{B\vadjust{\kern1pt}}C"#, "Vertical adjustments outside a packed paragraph"),
            (#"A\vadjust{\hbox{B\vadjust{\kern1pt}}}C"#, "Vertical adjustments outside a packed paragraph"),
            (#"$\vtop{\noindent g\hbox{B\vadjust{\kern1pt}}\par}$"#,
             "Vertical adjustments outside a packed paragraph"),
            (#"$\vtop{\noindent g$\vadjust{\kern1pt}$\par}$"#, "Unsupported math command"),
            (#"\vtop{\noindent g$\vadjust{\kern1pt}$\par}"#, "Unsupported math command"),
            (#"$\vtop{\hbox{A}\vadjust{\kern1pt}}$"#, "Unsupported material in a packed vbox")
        ] {
            XCTAssertThrowsError(try positions(body)) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(body) — \($0)")
            }
        }
    }
}
