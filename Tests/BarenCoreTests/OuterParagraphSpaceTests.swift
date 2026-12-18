import XCTest
@testable import BarenCore

final class OuterParagraphSpaceTests: XCTestCase {
    private func positions(_ body: String, builtin: Bool, top: String = "") throws -> [String: GlyphRun] {
        let source = #"""
        \documentclass{\#(builtin ? "baren" : "probe")}\pagestyle{empty}
        \begin{document}
        \baselineskip=12pt\hsize=42pt\parskip=0pt\relax
        \#(top)\noindent \#(body)\par\hbox{B}\noindent Q\par
        \end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
        let doc = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
        var runs: [String: GlyphRun] = [:]
        for run in doc.pages.flatMap(\.runs) {
            XCTAssertNil(runs.updateValue(run, forKey: run.text), "Repeated glyph \(run.text)")
        }
        return runs
    }

    func testSpaceFollowsItsLineWithoutStartingANewParagraph() throws {
        for builtin in [false, true] {
            for command in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#, #"\vspace{1pt}\vspace*{2pt}"#] {
                let same = try positions("g" + command + "a", builtin: builtin)
                let g = try XCTUnwrap(same["g"])
                let a = try XCTUnwrap(same["a"])
                XCTAssertEqual(a.ySP, g.ySP)
                XCTAssertEqual(a.xSP - g.xSP, 327_681)
                XCTAssertEqual(try XCTUnwrap(same["B"]).ySP - g.ySP, 983_040)
                XCTAssertEqual(try XCTUnwrap(same["Q"]).ySP - g.ySP, 1_769_472)

                let next = try positions("g" + command + #"\hfil\break a"#, builtin: builtin)
                let first = try XCTUnwrap(next["g"])
                XCTAssertEqual(try XCTUnwrap(next["a"]).ySP - first.ySP, 983_040)
                XCTAssertEqual(try XCTUnwrap(next["B"]).ySP - first.ySP, 1_769_472)
            }
        }
    }

    func testUnsupportedNestedMaterialDoesNotEscapeTheBox() {
        for (body, reason) in [
            (#"g$x\vspace{3pt}$a"#, "Unsupported math command"),
            (#"g\discretionary{\vspace{3pt}}{}{}a"#, "Vertical material inside a horizontal box"),
            (#"g\hbox{z\vspace*{3pt}}a"#, "Vertical material inside a horizontal box")
        ] {
            for builtin in [false, true] {
                let nested = #"\vbox{\hsize=42pt\noindent \#(body)\par}"#
                for example in [body, nested] {
                    XCTAssertThrowsError(try positions(example, builtin: builtin)) {
                        XCTAssertTrue(String(describing: $0).contains(reason), "\(example) — \($0)")
                    }
                }
            }
        }
    }

    func testLineSpacingBelowAHeadingOrAfterAnEarlierFootnote() throws {
        for prefix in [#"\twocolumn"#, #"\twocolumn[H]"#,
                       #"\skip\footins8pt\def\footnoterule{}\noindent X\insert\footins{\hbox{N}}\par"#] {
            for space in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#] {
                let runs = try positions("g" + space + "a", builtin: false, top: prefix)
                let y = try XCTUnwrap(runs["g"]).ySP
                XCTAssertEqual(try XCTUnwrap(runs["a"]).ySP, y)
                XCTAssertEqual(try XCTUnwrap(runs["B"]).ySP - y, 983_040)
                if prefix.contains("footins") { XCTAssertNotNil(runs["N"]) }
                if prefix.contains("[H]") { XCTAssertNotNil(runs["H"]) }
            }
        }
    }

    func testVerticalSpaceAtThePageTopAndBetweenParagraphs() throws {
        for builtin in [false, true] {
            func first(_ top: String) throws -> Int64 {
                let runs = try positions(#"g\par\vspace{3pt}\addvspace{2pt}\noindent a"#,
                                         builtin: builtin, top: top)
                let y = try XCTUnwrap(runs["g"]).ySP
                XCTAssertEqual(try XCTUnwrap(runs["a"]).ySP - y, 1_114_112)
                return y
            }
            let y = try first("")
            XCTAssertEqual(try first(#"\vspace{4pt}"#), y)
            // The zero-height rule takes the first line. Add the 12pt
            // baseline distance as well as the requested 4pt.
            XCTAssertEqual(try first(#"\vspace*{4pt}"#) - y, 16 * 65_536)
        }
    }

    func testSpacingAndAdjacentAdjustmentsArePreserved() throws {
        for builtin in [false, true] {
            for command in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#] {
                let word = try positions("g " + command + " a", builtin: builtin)
                XCTAssertEqual(try XCTUnwrap(word["a"]).xSP - XCTUnwrap(word["g"]).xSP, 546_134)
                let punct = try positions("g." + command + " a", builtin: builtin)
                XCTAssertEqual(try XCTUnwrap(punct["a"]).xSP - XCTUnwrap(punct["g"]).xSP, 800_997)
                let more = try positions("g" + command + #"\vadjust{\vskip2pt}"#, builtin: builtin)
                XCTAssertEqual(try XCTUnwrap(more["B"]).ySP - XCTUnwrap(more["g"]).ySP, 1_114_112)
            }
        }
    }
}
