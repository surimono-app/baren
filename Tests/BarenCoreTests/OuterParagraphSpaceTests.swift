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

    private func wrappedSpace(_ wrapped: String, _ body: String) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\makeatletter
        \newcount\called \newif\ifEnabled \Enabledtrue
        \def\before{\global\advance\called1\relax}
        \def\wrap#1#2{\expandafter\def\expandafter#2\expandafter{\expandafter
          \ifEnabled\expandafter#1\expandafter\fi#2}}
        \let\oldspace\vspace
        \#(wrapped)
        \begin{document}\#(body)
        \typeout{VS:count=\the\called}
        \end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#
        ], fontProfile: .computerModern)
    }

    func testVerticalSpaceCanBeWrappedByExpandingItsOriginalMeaningOnce() throws {
        let wrap = #"\wrap\before\vspace"#
        // LaTeX: 12pt baselines and exactly one 7pt skip. Each wrapper
        // can run once, but the saved dispatch must still insert one skip.
        for (setup, count) in [(wrap, 1), (wrap + wrap, 2), (wrap + #"\Enabledfalse"#, 0)] {
            for space in [#"\vspace{7pt}"#, #"\vspace*{7pt}"#, #"\let\sym=*\vspace\sym{7pt}"#] {
                let doc = try wrappedSpace(setup, #"\noindent A\par"# + space + #"\noindent B\par"#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("VS:") }, ["VS:count=\(count)"])
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text), ["A", "B"])
                XCTAssertEqual(try XCTUnwrap(runs.last).ySP - XCTUnwrap(runs.first).ySP, 19 * 65_536)
            }
        }
    }

    func testWrappedSpaceAttachesToTheLineInsideAPackedParagraph() throws {
        for (setup, count) in [(#"\wrap\before\vspace"#, 1), (#"\wrap\before\vspace\Enabledfalse"#, 0)] {
            for space in [#"\vspace{7pt}"#, #"\vspace*{7pt}"#] {
                let doc = try wrappedSpace(setup, #"""
                \setbox1\vbox{\noindent A\#(space)B\par\noindent C\par}
                \typeout{VS:h=\number\ht1}\box1
                """#)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("VS:") }, ["VS:h=1693012", "VS:count=\(count)"])
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text), ["A", "B", "C"])
                XCTAssertEqual(try XCTUnwrap(runs.last).ySP - XCTUnwrap(runs.first).ySP, 19 * 65_536)
            }
        }
    }

    func testSavedVerticalSpaceKeepsLiveHelpersAndBoxDimensions() throws {
        let doc = try wrappedSpace(#"\wrap\before\vspace"#, #"""
        \setbox1\vbox{\hbox{Q}\vspace{7pt}\hbox{Z}}\typeout{VS:h=\number\ht1}\box1
        \setbox1\vbox{\hbox{Q}\vspace*{2.125pt}\hbox{Z}}\typeout{VS:h=\number\ht1}\box1
        {\def\@vspace#1{\typeout{VS:local=#1}}\oldspace{9pt}}
        {\def\@vspacer#1{\typeout{VS:star=#1}}\oldspace*{8pt}}
        \noindent A\vspace{7pt plus 1pt} B\par\noindent C\par
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("VS:") }, [
            "VS:h=1693012", "VS:h=1373524", "VS:local=9pt", "VS:star=8pt", "VS:count=3"
        ])
        let runs = doc.pages.flatMap(\.runs).filter { ["A", "B", "C"].contains($0.text) }
        XCTAssertEqual(runs.map(\.text), ["A", "B", "C"])
        XCTAssertEqual(try XCTUnwrap(runs.last).ySP - XCTUnwrap(runs.first).ySP, 19 * 65_536)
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
