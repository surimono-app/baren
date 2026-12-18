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
