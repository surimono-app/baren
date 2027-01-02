import XCTest
@testable import BarenCore

final class DisplayAlignmentTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testDisplayLinesCentersRowsAndUsesLocalJot() throws {
        let result = try compile(#"""
        \baselineskip=12pt\jot=5pt\hsize=120pt
        \noindent X$$\displaylines{a\cr aaa\cr a}$$
        \typeout{OUTER=\number\baselineskip}
        """#)
        let runs = result.document.pages.flatMap(\.runs).filter { $0.text == "a" }
        XCTAssertEqual(runs.count, 5)
        guard runs.count == 5 else { return }
        XCTAssertEqual(runs[0].xSP, runs[2].xSP)
        XCTAssertEqual(runs[0].xSP, runs[4].xSP)
        XCTAssertEqual(runs[2].ySP - runs[0].ySP, 17 * 65536)
        XCTAssertEqual(runs[4].ySP - runs[2].ySP, 17 * 65536)
        XCTAssertEqual(result.document.messages, ["OUTER=786432"])
    }

    func testDisplayLinesUsesCurrentDisplayHelperAndPreservesSavedMeanings() throws {
        let result = try compile(#"""
        \makeatletter
        \let\saved\displaylines \def\displaylines#1{z}
        \def\displ@y{\typeout{CALLED}}
        $$\saved{x\cr y\cr}$$
        $$\displaylines{a}$$
        """#)
        XCTAssertEqual(result.document.messages, ["CALLED"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "xyz")
    }

    func testDisplayLinesKeepsAlignmentBoundaries() throws {
        for (source, message) in [
            (#"$\displaylines{a\cr b}$"#, "only material"),
            (#"$$x\displaylines{a\cr b}$$"#, "only material"),
            (#"$$\displaylines{a\cr b}x$$"#, "after display alignment"),
            (#"$$\displaylines{a&b\cr c}$$"#, "Extra alignment tab")
        ] {
            XCTAssertThrowsError(try compile(source)) {
                XCTAssertTrue(String(describing: $0).contains(message), "\(source) - \($0)")
            }
        }
    }

    func testDisplayAlignmentRejectsLabelsEvenWhenNoGlyphIsAppended() throws {
        for command in [#"\label{x}"#, #"\saved{x}"#] {
            for (prefix, suffix) in [(command, ""), ("", command)] {
                let body = #"\let\saved\label $$"# + prefix + #"\displaylines{a\cr b}"# + suffix + "$$"
                XCTAssertThrowsError(try compile(body)) {
                    let expected = prefix.isEmpty ? "after display alignment" : "only material"
                    XCTAssertTrue(String(describing: $0).contains(expected), "\(body) - \($0)")
                }
            }
        }
    }

    func testDisplayAlignmentChecksNonPaintingCommandsBeforeClosing() throws {
        for command in [#"\typeout{X}"#, #"\immediate\write16{X}"#, #"\aftergroup x"#,
                        #"\afterassignment x"#, #"\begingroup\endgroup"#, #"\setbox2=\hbox{x}"#,
                        #"\global\setbox2=\hbox{x}"#, #"\raise0pt\box2"#, #"\lower0pt\copy2"#,
                        #"\box2"#, #"\copy2"#, #"\write16{X}"#, #"\kern0pt"#, #"\penalty0"#] {
            let body = #"$$\halign{#\cr a\cr}"# + command + "$$"
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("after display alignment"), "\(body) - \($0)")
            }
        }
        let result = try compile(#"""
        \let\saved\label\def\label#1{\global\count7=19}
        $$\displaylines{a\cr b}\label{x}\def\temporary{T}\relax$$
        \typeout{VALUE=\number\count7}
        """#)
        XCTAssertEqual(result.document.messages, ["VALUE=19"])
    }

    func testDisplayAlignmentRejectsEmptyEnvironmentAndAliasedShift() throws {
        for command in [#"\begin{emptycase}\end{emptycase}"#, #"\shiftbox0pt\box2"#] {
            let source = #"""
            \documentclass{baren}\newenvironment{emptycase}{}{}
            \begin{document}\let\shiftbox\raise
            \[\displaylines{a}
            """# + command + #"\]\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                   fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("after display alignment"), "\(command) - \($0)")
            }
        }
    }

    func testPrimitiveDisplayAlignmentRetainsRowsAndColumnWidths() throws {
        let result = try compile(#"""
        \baselineskip=12pt
        \noindent X.
        $$\tabskip=0pt plus1fil\halign to90pt{\hfil#\hfil&&#\hfil\cr
          A&B&C\cr www&\omit ggg\cr}$$
        \noindent Z.
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        let c = try XCTUnwrap(runs.first { $0.text == "C" })
        let g = try XCTUnwrap(runs.first { $0.text == "g" })
        XCTAssertEqual(a.ySP, b.ySP)
        XCTAssertEqual(b.ySP, c.ySP)
        XCTAssertEqual(g.ySP - b.ySP, 12 * 65536)
        XCTAssertEqual(g.xSP, b.xSP)
    }

    func testEachAlignmentRowWritesItsActualShippedPage() throws {
        let result = try compile(#"""
        \textheight=50pt\baselineskip=12pt
        \newwrite\out\immediate\openout\out=rows.txt
        \noindent X.
        $$\halign{#\hfil\cr
          A\write\out{A=\thepage}\cr
          \noalign{\penalty-10000}
          B\write\out{B=\thepage}\cr}$$
        """#)
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["X.A", "B"])
        XCTAssertEqual(result.auxiliary.files["rows.txt"], "A=1\nB=2\n")
    }

    func testDisplayIndentMovesRowsAndBareRulesButLeavesGapBoxesAtTheirOwnOrigin() throws {
        for shift in [-300013, 0, 300013] {
            let result = try compile(#"""
            \setbox0=\hbox{C}
            \noindent X\par
            $$\displayindent=\#(shift)sp\relax
            \halign{#\cr
              L\cr
              \noalign{\hbox{H}\copy0\box0\vbox{\hbox{V}}}
              \noalign{\hrule height1pt\vbox{\hrule width1pt height1pt}}
              R\cr}$$
            """#)
            let runs = result.document.pages.flatMap(\.runs)
            let left = try XCTUnwrap(runs.first { $0.text == "X" }).xSP
            let row = left + Int64(shift)
            XCTAssertEqual(runs.map(\.text).joined(), "XLHCCVR")
            XCTAssertEqual(runs.map(\.xSP), [left, row, left, left, left, left, row])
            XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.xSP), [row, left])
        }
    }

    func testDisplayRegistersAreLocalAndUseTheCurrentMeasure() throws {
        let result = try compile(#"""
        \displaywidth=7pt\displayindent=9pt\hsize=100pt
        \everydisplay{\typeout{DISPLAY=\number\displaywidth/\number\displayindent}}
        \noindent X$$\halign to\displaywidth{#\hfil\cr A\cr}$$
        \typeout{OUTER=\number\displaywidth/\number\displayindent}
        """#)
        XCTAssertEqual(result.document.messages, ["DISPLAY=6553600/0", "OUTER=458752/589824"])
    }

    func testTemplateMathShiftDoesNotConsumeTheEntryBeforeOpeningItsGroup() throws {
        let result = try compile(#"$$\halign{$#$&$#$\cr a&b\cr c&d\cr}$$"#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "abcd")
        XCTAssertEqual(runs[0].ySP, runs[1].ySP)
        XCTAssertEqual(runs[2].ySP, runs[3].ySP)
        XCTAssertGreaterThan(runs[2].ySP, runs[0].ySP)
    }

    func testNFSSSizeMacroChangesThePhysicalFontWithoutFontsizeCommand() throws {
        let result = try compile(#"""
        \makeatletter
        $x_{\hbox{\let\f@size\sf@size\selectfont L}}
          +y_{\hbox{\let\f@size\ssf@size\selectfont T}}$
        \makeatother
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        let l = try XCTUnwrap(runs.first { $0.text == "L" })
        let t = try XCTUnwrap(runs.first { $0.text == "T" })
        XCTAssertEqual(l.texFont, "cmr7")
        XCTAssertEqual(l.sizeSP, 7 * 65536)
        XCTAssertEqual(t.texFont, "cmr5")
        XCTAssertEqual(t.sizeSP, 5 * 65536)
    }

    func testDisplaySkipsUseTheTextFontSelectedAtTheEndOfTheParagraph() throws {
        // Reference LaTeX at the last width that uses the full skips. In
        // the mixed cases the final glyph and the selected font differ.
        let cases: [(Int, String, Int)] = [
            (8, "T", 3_450_156),
            (9, #"\bfseries T"#, 4_217_373),
            (10, #"\ttfamily T"#, 3_932_127),
            (12, "T", 4_769_697),
            (10, #"T\bfseries"#, 4_452_793),
            (10, #"{\ttfamily T}"#, 3_801_087),
            (10, #"T\fontsize{12pt}{20pt}\selectfont"#, 4_604_049),
            (10, #"T\fontsize{12pt}{20pt}"#, 4_145_333),
            (10, #"T\fontseries{bx}"#, 4_059_597)
        ]
        for (size, text, threshold) in cases {
            for delta in [0, 1] {
                let result = try compile(#"""
                \fontsize{\#(size)pt}{20pt}\selectfont
                \abovedisplayskip=8pt\abovedisplayshortskip=3pt
                \belowdisplayskip=7pt\belowdisplayshortskip=4pt
                \noindent \#(text)$$\displaywidth=\#(threshold + delta)sp\relax A$$Z\par
                """#)
                let page = try XCTUnwrap(result.document.pages.first)
                let before = try XCTUnwrap(page.runs.first { $0.text == "T" })
                let formula = try XCTUnwrap(page.runs.first { $0.text == "A" })
                let after = try XCTUnwrap(page.runs.first { $0.text == "Z" })
                let label = "\(size)pt \(text) +\(delta)sp"
                XCTAssertEqual(formula.ySP - before.ySP, (delta == 0 ? 28 : 23) * 65_536, label)
                XCTAssertEqual(after.ySP - formula.ySP, (delta == 0 ? 27 : 24) * 65_536, label)
            }
        }
    }

    func testChangingTheTextFaceAfterParagraphClosureCannotMoveTheDisplay() throws {
        let point = SourcePoint(file: "display.tex", line: 1, column: 1)
        let skips = DisplaySkips(above: TeXGlue(widthSP: 8 * 65_536),
                                 aboveShort: TeXGlue(widthSP: 3 * 65_536))
        var parameters = MathParameters(usesComputerModern: true)
        parameters.displayWidthOverrideSP = 4_059_598
        for (before, after, distance) in [(TextFace.regular, TextFace.bold, 23),
                                          (.bold, .regular, 28)] {
            var layout = try ParagraphLayout.start(profile: .computerModern)
            let events: [EngineEvent] = [
                .fontSelection(sizeSP: 10 * 65_536, baselineSP: 20 * 65_536),
                .indent(false, point), .text("T", point), .fontFace(before),
                .beginDisplayMath(implicitParagraph: true, verticalBracketWidthSP: nil, point),
                .fontFace(after), .configuredDisplayMath("A", point, skips, parameters),
                .paragraph
            ]
            let document = try layout.build(EngineResult(events: events, inputs: [], messages: []))
            let runs = document.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first { $0.text == "T" })
            let formula = try XCTUnwrap(runs.first { $0.text == "A" })
            XCTAssertEqual(formula.ySP - first.ySP, Int64(distance) * 65_536)
        }
    }

    func testEquationNumberUsesTheSymbolQuadAtTheOneSpBoundary() throws {
        // Reference LaTeX. At 8pt and 9pt the optical symbol font has a
        // wider quad than the scaled 10pt face. At 12pt the text face
        // and symbol face also have different quads.
        for (size, threshold) in [(8, 1_686_120), (9, 1_835_359), (10, 1_984_289), (12, 2_347_631)] {
            for (command, separate) in [(#"\eqno"#, 20), (#"\leqno"#, -20)] {
                for width in [threshold - 1, threshold] {
                    let result = try compile(#"""
                    \fontsize{\#(size)pt}{20pt}\selectfont
                    \abovedisplayskip=8pt\abovedisplayshortskip=3pt
                    \belowdisplayskip=7pt\belowdisplayshortskip=4pt
                    \noindent T$$\displaywidth=\#(width)sp\relax A\#(command)(1)$$Z\par
                    """#)
                    let page = try XCTUnwrap(result.document.pages.first)
                    let body = try XCTUnwrap(page.runs.first { $0.text == "A" })
                    let number = try XCTUnwrap(page.runs.first { $0.text == "1" })
                    let expected = width == threshold ? 0 : separate * 65_536
                    XCTAssertEqual(number.ySP - body.ySP, Int64(expected), "\(size)pt \(command) \(width)sp")
                }
            }
        }
    }

    func testWideEquationNumbersStayWithTheirFormulaOnSeparateLines() throws {
        let result = try compile(#"""
        \hsize=60pt\textheight=70pt
        \noindent Before.
        $$a+b+c+d+e+f\eqno(1)$$
        \noindent Middle.
        $$u+v+w+x+y+z\leqno(2)$$
        """#)
        let pages = result.document.pages
        let rightPage = try XCTUnwrap(pages.first { $0.runs.contains { $0.text == "f" } })
        let rightFormula = try XCTUnwrap(rightPage.runs.first { $0.text == "f" })
        let rightTag = try XCTUnwrap(rightPage.runs.first { $0.text == "1" })
        XCTAssertGreaterThan(rightTag.ySP, rightFormula.ySP)
        let leftPage = try XCTUnwrap(pages.first { $0.runs.contains { $0.text == "z" } })
        let leftFormula = try XCTUnwrap(leftPage.runs.first { $0.text == "z" })
        let leftTag = try XCTUnwrap(leftPage.runs.first { $0.text == "2" })
        XCTAssertLessThan(leftTag.ySP, leftFormula.ySP)
    }

    func testRunningRulesUseTheAlignmentWidthInsideWiderContainers() throws {
        let result = try compile(#"""
        $$\halign to30pt{#\hfil\cr A\cr\noalign{\hrule height1pt}B\cr}$$
        \vbox{\halign to20pt{#\hfil\cr A\cr\noalign{\hrule height1pt}B\cr}\hbox to60pt{V\hfil}}
        $$\halign to30pt{#\hfil\cr A\cr\noalign{\hrule width17pt height1pt}B\cr}$$
        """#)
        XCTAssertEqual(result.document.pages.flatMap(\.rules).map(\.widthSP), [30, 20, 17].map { $0 * 65536 })
    }

    func testDisplayShrinkKeepsTheOverfullDiagnostic() throws {
        let result = try compile(#"$$\hbox to400pt{First\hfil Last}$$"#)
        XCTAssertTrue(result.document.messages.contains { $0.contains("Overfull display math") })
    }

    func testMathMaterialCannotBeLostAroundAlignment() throws {
        for source in [#"$$x\halign{#\cr A\cr}$$"#,
                       #"$$\halign{#\cr A\cr}x$$"#,
                       #"$\halign{#\cr A\cr}$"#,
                       #"$$\halign{#\cr A\cr}\eqno(1)$$"#] {
            XCTAssertThrowsError(try compile(source))
        }
    }
}
