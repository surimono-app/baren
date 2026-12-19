import XCTest
@testable import BarenCore

final class FloatLayoutTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> CompilationOutput {
        let cls = #"""
            \ProvidesClass{floats}
            \textwidth=150pt\textheight=120pt\onecolumn
            \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
            \def\fnum@figure{Figure\nobreakspace\thefigure}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \long\def\@makecaption#1#2{\vskip5pt\noindent#1: #2\par}
            """#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": "\\documentclass{floats}\n" + preamble + "\n\\begin{document}" + body + "\\end{document}",
            "floats.cls": cls
        ])
    }

    func testInlineFloatMigratesWithTheSelectedExpandedLine() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \textwidth=345pt\textheight=550pt\onecolumn\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let source = #"""
        \documentclass{floats}
        \begin{document}
        \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
        \efcode\F65=1000 \pdfadjustspacing=2 \pdfprotrudechars=2
        \lpcode\F65=40 \rpcode\F65=60
        \hsize=29pt \pretolerance=10000 \tolerance=10000
        \spaceskip=3pt plus 1pt minus 2pt\relax \parindent=0pt
        \noindent X\par
        \noindent A A\begin{figure}[ht]\centering\rule{8pt}{4pt}\end{figure} A A A\par
        \end{document}
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "floats.cls": cls],
                                                  fontProfile: .computerModern, engineProfile: engine)
            let page = try XCTUnwrap(result.document.pages.first)
            let left = try XCTUnwrap(page.runs.first).xSP
            let letters = page.runs.filter { $0.text == "A" }
            XCTAssertEqual(letters.map { $0.xSP - left }, [-26_214, 706_151, 1_438_515, -26_214, 661_915])
            XCTAssertEqual(letters.map(\.horizontalPermille), [1020, 1020, 1020, nil, nil])
            let first = try XCTUnwrap(letters.first)
            let last = try XCTUnwrap(letters.last)
            XCTAssertEqual(page.rules.count, 1)
            let rule = try XCTUnwrap(page.rules.first)
            XCTAssertEqual(rule.widthSP, 8 * 65_536)
            XCTAssertGreaterThan(rule.ySP, first.ySP)
            XCTAssertLessThan(rule.ySP, last.ySP)

            // Moving the marker across the space moves the float below
            // the second line. It must still expose that line's first A.
            let moved = source.replacingOccurrences(of: #"\noindent A A\begin"#, with: #"\noindent A A A \begin"#)
                .replacingOccurrences(of: #"\end{figure} A A A"#, with: #"\end{figure} A A"#)
            let other = try Baren.compileProject(entry: "main.tex", files: ["main.tex": moved, "floats.cls": cls],
                                                 fontProfile: .computerModern, engineProfile: engine)
            let after = try XCTUnwrap(other.document.pages.first)
            let shifted = after.runs.filter { $0.text == "A" }
            XCTAssertEqual(shifted.map(\.xSP), letters.map(\.xSP))
            XCTAssertEqual(shifted.map(\.horizontalPermille), letters.map(\.horizontalPermille))
            XCTAssertEqual(after.rules.count, 1)
            XCTAssertGreaterThan(try XCTUnwrap(after.rules.first).ySP, try XCTUnwrap(shifted.last).ySP)
        }
    }

    func testMinipageTextWidthRestoreDoesNotResizeTheFloatFrame() throws {
        // The document is wider than a single-column float. Only hsize
        // changes the measure inside that frame, including after a group.
        let bodies: [(String, Int64, Int64)] = [
            (#"\begin{minipage}[t]{.48\linewidth}A\end{minipage}\hfill\begin{minipage}[t]{.48\linewidth}B\end{minipage}"#,
             0, 7_821_131),
            (#"\vbox{\hsize=100pt\begin{minipage}{50pt}A\end{minipage}\par B}"#, 1_638_400, 3_044_693),
            (#"\parbox{100pt}{\begin{minipage}{50pt}A\end{minipage}\par B}"#, 4_243_456, 4_243_456),
            (#"{\textwidth=58pt\noindent A\par}\noindent B\par"#, 7_274_496, 7_288_149),
            (#"{\textwidth=58pt\hsize=56pt\noindent A\par}\noindent B\par"#, 1_589_248, 7_288_149)
        ]
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=469pt\textheight=550pt
        \columnsep=10pt\twocolumn\pagestyle{empty}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        for (body, first, second) in bodies {
            let source = #"""
            \documentclass{cols}
            \begin{document}
            \noindent First.\par
            \begin{figure}[ht]\centering
            \#(body)
            \end{figure}
            \noindent Second.\par
            \end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "cols.cls": cls],
                                                  fontProfile: .computerModern, engineProfile: .dvi)
            let runs = try XCTUnwrap(result.document.pages.first).runs
            let left = try XCTUnwrap(runs.first).xSP
            XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "A" }).xSP - left, first, body)
            XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "B" }).xSP - left, second, body)
        }
    }

    func testInterlinePenaltyInAFloatCannotTriggerTheOuterPageBuilder() throws {
        for placement in ["h", "t", "b"] {
            func document(_ penalty: Int) throws -> PageDocument {
                try compile(#"""
                \noindent X\par\begin{figure}[\#(placement)]
                \interlinepenalty=\#(penalty)\relax\noindent A\\B\\C\par
                \end{figure}\noindent Y\par
                """#).document
            }
            let regular = try document(0)
            XCTAssertEqual(regular.pages.count, 1)
            XCTAssertEqual(regular.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "B", "C", "X", "Y"])
            // The line-number package uses penalties below the ordinary
            // forced break threshold. Both kinds stay inside the float.
            for penalty in [-10_000, -32_000, -80_000] {
                let result = try document(penalty)
                XCTAssertEqual(result.pages.count, regular.pages.count, placement)
                let actual = result.pages.flatMap(\.runs)
                let expected = regular.pages.flatMap(\.runs)
                XCTAssertEqual(actual.map(\.text), expected.map(\.text), placement)
                XCTAssertEqual(actual.map(\.xSP), expected.map(\.xSP), placement)
                XCTAssertEqual(actual.map(\.ySP), expected.map(\.ySP), placement)
            }
        }
    }

    func testColumnHeadingKeepsForcedCuts() throws {
        let heading = #"\twocolumn[{\interlinepenalty=-32000\relax\noindent A\\B\\C\par}]\noindent X\par"#
        let result = try compile(heading).document
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "B", "C", "X"])
    }

    func testTallFloatCannotBypassTheHeightLimit() {
        let source = #"\begin{figure}[t]\baselineskip=1500pt\noindent A\\B\\C\par\end{figure}"#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Float exceeds"), String(describing: $0))
        }
    }

    func testOrdinaryParagraphKeepsItsForcedPageBreaks() throws {
        let body = #"\interlinepenalty=-10000\clubpenalty=0\widowpenalty=0\noindent A\\B\\C\par"#
        let pages = try compile(body).document.pages
        XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "C"])
    }

    func testStockFloatReturnsAForbiddenPenaltyAfterItsPlacement() throws {
        let probe = #"\edef\snap{\number\lastnodetype/\number\lastpenalty/\the\lastskip}\typeout{TAIL:\snap}"#
        let before = #"\noindent A\par\vskip6pt plus1pt minus.5pt\relax"#
        // The returned special penalty remains visible even when the float
        // is deferred. Removing a pending skip exposes that penalty again.
        for option in ["h", "t", "b", "p", "!htbp"] {
            let figure = #"\begin{figure}[\#(option)]\noindent X\end{figure}"#
            let doc = try compile(before + figure + probe + #"\vskip3pt\relax"# + probe
                + #"\unskip"# + probe + #"\noindent Z"#).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") },
                           ["TAIL:13/10000/0.0pt", "TAIL:11/0/3.0pt", "TAIL:13/10000/0.0pt"], option)
        }
    }

    func testLineSpaceAndFloatKeepTheirSourceOrder() throws {
        let figure = #"\begin{figure}[t]X\end{figure}"#
        let probe = #"\edef\res{\number\lastnodetype/\number\lastskip}\typeout{TAIL:\res}"#
        for space in [#"\vspace{3pt}"#, #"\vspace*{3pt}"#] {
            for (body, expected) in [(figure + space, "11/0"), (space + figure, "13/0")] {
                let doc = try compile(#"\noindent A"# + body + #"B\par"# + probe + #"\noindent Q\par"#).document
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:" + expected], body)
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.text == "X" }.count, 1)
                let first = try XCTUnwrap(runs.first { $0.text == "A" })
                XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "B" }).ySP, first.ySP)
                XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "Q" }).ySP - first.ySP, 983_040)
            }
        }
    }

    func testStockFloatRespectsTheMigrationOrderOfItsLine() throws {
        let figure = #"\begin{figure}[h]\noindent X\end{figure}"#
        let mark = #"\mark{R}"#
        let note = #"\insert\footins{\hbox{N}}"#
        let probe = #"\edef\snap{\number\lastnodetype/\number\lastpenalty}\typeout{TAIL:\snap}"#
        for (body, expected) in [(figure, "13/10000"), (mark + figure, "13/10000"),
                                 (note + figure, "13/10000"), (figure + mark, "5/0"),
                                 (figure + note, "4/0"), (figure + #"\write16{OUT}"#, "13/10000"),
                                 (figure + #"B\hfil\break C"#, "1/0")] {
            let doc = try compile(#"\noindent Q\par\noindent A"# + body + #"B\par"# + probe
                + #"\noindent Z"#, preamble: #"\skip\footins=8pt\def\footnoterule{}"#).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:" + expected], body)
        }
    }

    func testStockFloatReturnAtTheTopAndAfterMultipleFigures() throws {
        let probe = #"\edef\snap{\number\lastnodetype/\number\lastpenalty}\typeout{TAIL:\snap}"#
        let top = #"\begin{figure}[t]T\end{figure}"#
        let deferred = #"\begin{figure}[p]P\end{figure}"#
        let mark = #"\mark{R}"#
        for (body, expected) in [(top, "13/10000"), (#"\hbox{A}\penalty-10000 "# + deferred, "13/10000"),
                                 (#"\noindent A"# + top + mark + deferred + #"B\par"#, "13/10000"),
                                 (#"\noindent A"# + deferred + top + mark + #"B\par"#, "5/0")] {
            let doc = try compile(body + probe + #"\noindent Z"#).document
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TAIL:") }, ["TAIL:" + expected], body)
        }
        let adjustment = #"\vadjust{\penalty17 }"#
        for mixed in [adjustment + top, top + adjustment] {
            XCTAssertThrowsError(try compile(#"\noindent A"# + mixed + #"B\par"# + probe)) {
                XCTAssertTrue(String(describing: $0).contains("vertical adjustments with floating material"), "\($0)")
            }
        }
    }

    func testFloatAfterCarriedNoteChecksTheNewColumn() throws {
        for vertical in [true, false] {
            let figure = #"\begin{figure}[h]G\end{figure}"#
            let suffix = vertical ? #"B\par"# + figure : figure + #"B\par"#
            let result = try compile(#"""
                \noindent E\par\noindent F\par\noindent
                \rule{0pt}{12pt}A\insert\footins{\hbox{X}}\#(suffix)\noindent D
                """#, preamble: #"\textheight=30pt\onecolumn\skip\footins=9pt plus4pt minus2pt\def\footnoterule{}"#)
            XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["EF", "ABX", "D", "G"])
        }
    }

    func testFloatRejectsUnresolvedSplitAfterEarlierBreak() throws {
        XCTAssertThrowsError(try compile(#"""
            \noindent E\par\noindent
            \rule{0pt}{80pt}A\insert\footins{\hbox{X}}B\par\begin{figure}[h]G\end{figure}\noindent D
            """#, preamble: #"\textheight=30pt\onecolumn\skip\footins=9pt plus4pt minus2pt\def\footnoterule{}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Float placement after a split insertion"),
                          String(describing: $0))
        }
    }

    func testFloatWithNoParagraphRestoresCenterSpacing() throws {
        let source = #"""
            \noindent A\par\begin{figure}[h]\hbox{X}\end{figure}
            \makeatletter\if@minipage\typeout{LEAKED}\else\typeout{RESTORED}\fi\makeatother
            \begin{center}Y\end{center}\noindent B
            """#
        let spaced = try compile(source, preamble: #"\topsep=8pt\partopsep=2pt"#)
        let plain = try compile(source, preamble: #"\topsep=0pt\partopsep=0pt"#)
        XCTAssertTrue(spaced.document.messages.contains("RESTORED"))
        let withSpace = try XCTUnwrap(spaced.document.pages.first?.runs.first { $0.text == "Y" })
        let withoutSpace = try XCTUnwrap(plain.document.pages.first?.runs.first { $0.text == "Y" })
        XCTAssertEqual(withSpace.ySP - withoutSpace.ySP, 10 * 65_536)
    }

    func testInitialSpaceBeforeCenterSuppressedInMinipage() throws {
        let source = #"\noindent A\par\begin{minipage}{100pt}\addvspace{14pt}\begin{center}X\end{center}\end{minipage}\par\noindent B"#
        let plain = try compile(source.replacingOccurrences(of: #"\addvspace{14pt}"#, with: ""),
                                preamble: #"\topsep=0pt\partopsep=0pt"#)
        let spaced = try compile(source, preamble: #"\topsep=8pt\partopsep=2pt"#)
        XCTAssertEqual(spaced.document.pages.flatMap(\.runs).map(\.text).joined(), "AXB")
        XCTAssertEqual(spaced.document.pages.flatMap(\.runs).map(\.ySP),
                       plain.document.pages.flatMap(\.runs).map(\.ySP))
    }

    func testForcedCenterBoundariesStayInsideTheFloatBox() throws {
        let source = #"\noindent A\par\begin{figure}[h]\begin{center}B\end{center}\end{figure}\noindent C"#
        let ordinary = try compile(source, preamble: #"\topsep=8pt\partopsep=2pt"#)
        let forced = try compile(source, preamble: #"""
            \makeatletter\topsep=8pt\partopsep=2pt
            \@beginparpenalty=-10000\relax\@endparpenalty=-10000\relax\makeatother
            """#)
        XCTAssertEqual(forced.document.pages.count, 1)
        XCTAssertEqual(forced.document.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
        XCTAssertEqual(forced.document.pages.flatMap(\.runs).map(\.ySP),
                       ordinary.document.pages.flatMap(\.runs).map(\.ySP))
    }

    func testSpacesBetweenFloatPlacementLetters() throws {
        func compose(_ options: String) throws -> [Int64] {
            let result = try compile("Lead.\\par\\begin{figure}[" + options + "]Box.\\end{figure}Tail.")
            return result.document.pages.flatMap { $0.runs.map(\.ySP) }
        }
        XCTAssertEqual(try compose(" !ht"), try compose("!ht"))
        XCTAssertEqual(try compose("h t"), try compose("ht"))
    }

    func testRunInHeadingWaitsForParagraphAfterVerticalFigure() throws {
        let result = try compile(#"""
            \titlehere{Title}\begin{figure}[h]Box.\caption{First.}\end{figure}Body.
            """#, preamble: #"""
            \makeatletter\newcounter{paragraph}
            \def\titlehere{\@startsection{paragraph}{4}{0pt}{3pt}{-4pt}{\bfseries}}\makeatother
            """#)
        let text = result.document.pages.flatMap(\.runs).map(\.text).joined()
        let box = try XCTUnwrap(text.range(of: "Box."))
        let title = try XCTUnwrap(text.range(of: "Title"))
        let body = try XCTUnwrap(text.range(of: "Body."))
        XCTAssertLessThan(box.lowerBound, title.lowerBound)
        XCTAssertLessThan(title.lowerBound, body.lowerBound)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.role == "heading" }.map(\.text).joined(), "Title")
        let aux = try XCTUnwrap(result.auxiliary.files["main.aux"])
        let figure = try XCTUnwrap(aux.range(of: #"\@writefile{lof}"#))
        let contents = try XCTUnwrap(aux.range(of: #"\@writefile{toc}"#))
        XCTAssertLessThan(figure.lowerBound, contents.lowerBound)
    }

    func testDeferredCaptionAndLabelTakeTheShippedFloatPage() throws {
        let result = try compile(#"Start.\begin{figure}[p]Box.\caption[Short]{Full title}\label{f}\end{figure}\clearpage Page \pageref{f}."#)
        XCTAssertEqual(result.document.pages.count, 3)
        let text = result.document.pages.map { $0.runs.map(\.text).joined() }
        XCTAssertTrue(text[0].contains("Start."))
        XCTAssertTrue(text[1].contains("Figure1:Fulltitle"))
        XCTAssertTrue(text[2].contains("Page2."))
        let aux = try XCTUnwrap(result.auxiliary.files["main.aux"])
        XCTAssertTrue(aux.contains(#"\newlabel{f}{{1}{2}"#))
        XCTAssertTrue(aux.contains(#"\numberline {1}{\ignorespaces Short}}{2}"#))
        XCTAssertTrue(result.auxiliary.unresolved.isEmpty)
    }

    func testHorizontalFloatPreservesSpacesAndRunsAfterItsSourceLine() throws {
        let result = try compile(#"Left \begin{figure}[h]Box.\end{figure} Right.\par End."#)
        let runs = result.document.pages[0].runs
        func run(_ word: String) throws -> GlyphRun { try XCTUnwrap(runs.first { $0.text == word }) }
        let a = try run("Left"), b = try run("Right."), box = try run("Box."), end = try run("End.")
        XCTAssertEqual(a.ySP, b.ySP)
        XCTAssertLessThan(b.ySP, box.ySP)
        XCTAssertLessThan(box.ySP, end.ySP)
        let plain = try compile("Left Right.")
        XCTAssertEqual(b.xSP, plain.document.pages[0].runs.first { $0.text == "Right." }?.xSP)
    }

    func testSingleColumnUsesFinalPreambleWidthInsideAndOutsideFloat() throws {
        let result = try compile(#"""
            \typeout{body/\the\hsize/\the\linewidth/\the\columnwidth}
            \begin{figure}[h]\typeout{float/\the\hsize/\the\linewidth/\the\columnwidth}X.\end{figure}
            """#, preamble: #"\setlength{\textwidth}{95pt}"#)
        XCTAssertTrue(result.document.messages.contains("body/95.0pt/95.0pt/95.0pt"))
        XCTAssertTrue(result.document.messages.contains("float/95.0pt/95.0pt/95.0pt"))
    }

    func testGlobalPDFWidthInsideFloatSurvivesButLocalHeightStaysInTheFloat() throws {
        let output = try compile(#"""
            First.\par
            \begin{figure}[ht]\pdfpageheight=199pt\global\pdfpagewidth=250pt
            \rule{20pt}{5pt}\end{figure}
            Second.\newpage Third.
            """#, preamble: #"\pdfpageheight=300pt"#)
        let pages = output.document.pages
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages.map(\.mediaWidthSP), [250*65536,250*65536])
        XCTAssertEqual(pages.map(\.mediaHeightSP), [300*65536,300*65536])
    }

    func testStoredMaterialSurvivesFloatWithTeXRegisterScoping() throws {
        let result = try compile(#"""
            \setbox0=\hbox{Outer}
            \begin{figure}[p]
              \setbox0=\hbox{Local}\global\setbox1=\hbox{Saved}
              \leavevmode\copy0\copy1
            \end{figure}
            \leavevmode\copy0\copy1\box1\copy1\par
            \begin{figure}[p]\leavevmode\copy0\end{figure}
            """#)
        let text = result.document.pages.map { $0.runs.map(\.text).joined() }
        XCTAssertTrue(text[0].contains("OuterSavedSaved"))
        XCTAssertFalse(text[0].contains("Local"))
        XCTAssertTrue(text[1].contains("LocalSavedOuter"))
    }

    func testMisplacedCaptionNestedFloatsAndUnknownPlacementAreDiagnosed() throws {
        for (body, message) in [
            (#"\caption{Lost}"#, "Caption outside a float"),
            (#"\begin{figure}\begin{figure}X\end{figure}\end{figure}"#, "outer paragraph mode"),
            (#"\begin{figure}[q]Text\end{figure}"#, "Invalid float placement")
        ] {
            XCTAssertThrowsError(try compile(body)) { error in
                XCTAssertTrue(String(describing: error).contains(message), String(describing: error))
            }
        }
    }
}
