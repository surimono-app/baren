import Foundation
import XCTest
@testable import BarenCore

final class MarginProtrusionTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/margin-protrusion")

    private func compile(_ name: String) throws -> PageDocument {
        try Baren.compileProject(entry: name + ".tex", root: fixtures,
            maxPasses: 1, texmf: ReferenceTeX.current.distribution(),
            fontProfile: .computerModern, engineProfile: .dvi).document
    }

    private func rows(_ document: PageDocument) -> [[Int64]] {
        document.pages.flatMap { page in
            var rows: [[Int64]] = []
            var y: Int64?
            for run in page.runs {
                if run.ySP != y {
                    rows.append([])
                    y = run.ySP
                }
                rows[rows.count - 1].append(run.xSP)
            }
            return rows
        }
    }

    func testInitialForbiddenPenaltyKeepsTheFirstGlyphMargin() throws {
        // LaTeX and pdfLaTeX, cmr10: A protrudes 2pt, even past
        // the empty raised box. A nonempty box supplies its own edge.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for level in [1, 2] {
                let source = #"""
                \documentclass{baren}\pagestyle{empty}\begin{document}
                \lpcode\font65=200 \pdfprotrudechars=\#(level)
                \noindent\penalty10000 A\par
                \noindent\penalty10001\raise3pt\hbox{}A\par
                \noindent\penalty10000\lower3pt\hbox{}A\par
                \noindent\penalty10000\raise3pt\hbox to 1pt{}A\par
                \noindent\penalty10000\hbox{X}A\par
                \pdfprotrudechars=0 \noindent A\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                XCTAssertEqual(runs.map(\.text).joined(), "AAAAXAA")
                XCTAssertEqual(runs.prefix(5).map { $0.xSP - origin }, [-131072, -131072, -131072, 65536, 0])
            }
        }
    }

    func testLeadingPenaltyKeepsBreakScoringAndHyphenatedSpelling() throws {
        // latex / pdflatex, offsets relative to the final X. Only level
        // two considers the first A's left margin when choosing a break.
        let cases: [(String, [[Int64]])] = [
            (#"""
            \pdfprotrudechars=1 \lpcode\font65=200
            \hsize=19pt \rightskip=0pt plus100pt \spaceskip=3pt \parindent=0pt
            \noindent\penalty10000 A A. ZZ\par
            """#, [[-131072], [-131072, 360449], [0, 400498], [0]]),
            (#"""
            \pdfprotrudechars=2 \lpcode\font65=200
            \hsize=19pt \rightskip=0pt plus100pt \spaceskip=3pt \parindent=0pt
            \noindent\penalty10000 A A. ZZ\par
            """#, [[-131072, 557057, 1048578], [0, 400498], [0]]),
            (#"""
            \font\F=cmr10\F\pdffontexpand\F 20 20 1 autoexpand\relax
            \pdfadjustspacing=2 \pdfprotrudechars=2 \lpcode\F12=125 \rpcode\F12=60 \lpcode\F65=125
            \hsize=23pt \hyphenation{de-fine}
            \spaceskip=2pt plus 2pt minus 2pt\parindent=0pt\pretolerance=-1 \tolerance=10000
            \noindent\penalty10000 A define B define C.\par
            """#, [[-81920, 616038, 987410, 1284506], [-81920, 289452, 660824], [0, 616038, 987410, 1284506],
                   [-81920, 274888, 631696, 917142, 1380992], [0]])
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, expected) in cases {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\begin{document}
                \#(body)
                \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent X\par\end{document}
                """#
                let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
                let doc = try Baren.compile(entry: "main.tex", files: ["probe.cls": cl, "main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                let origin = try XCTUnwrap(doc.pages.first?.runs.last?.xSP)
                XCTAssertEqual(rows(doc).map { $0.map { $0 - origin } }, expected, body)
            }
        }
    }

    func testCodesFollowPhysicalInstanceAndIgnoreGrouping() throws {
        let document = try compile("01-state")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("MT:") }, [
            "MT:initial=0/0/0", #"MT:identity=\pdfprotrudechars/\lpcode/\rpcode"#,
            "MT:metrics=655361/491521/182045/0", "MT:after=1/100/0", "MT:inside=1/100/200",
            "MT:outside=0/100/200", "MT:other=0/0", "MT:clamped=-3/-1000/1000",
            "MT:negative=-3/-111/12", "MT:missing=90/123"
        ])
    }

    // latex, 02-edges.tex. Positions in sp from the left paper edge.
    private let signedEdgeRows: [[Int64]] = [
        [8799519, 9726123, 10190338],
        [8733983, 9857195, 10321410],
        [8799519, 9726123, 10190338],
        [8865710, 9593741, 10057956],
        [8733328, 9858506, 10322721]
    ]

    func testPackingRecomputesSpacingAndRoundsSignedQuads() throws {
        let doc = try compile("02-edges")
        XCTAssertEqual(rows(doc), signedEdgeRows)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.advanceSP),
                       Array(repeating: [491521, 464215, 182045], count: 5).flatMap { $0 })
    }

    func testSansAndItalicProtrusionUseTheSelectedPhysicalQuad() throws {
        // Positions in latex's DVI, relative to the first (neutral) A.
        let cases: [(String, Int, [Int64], [Int64])] = [
            ("cmss12", -101, [0, 10040616 - 8799519, 10551699 - 8799519],
             [8877293 - 8799519, 9885068 - 8799519, 10396151 - 8799519]),
            ("cmssbx10", 101, [0, 9948579 - 8799519, 10525299 - 8799519],
             [8712146 - 8799519, 10123325 - 8799519, 10700045 - 8799519]),
            ("cmti7", 101, [0, 1_029_527, 1_676_471], [-95_821, 1_221_169, 1_868_113]),
            ("cmti8", 101, [0, 1_113_563, 1_707_212], [-87_152, 1_287_867, 1_881_516]),
            ("cmti9", 101, [0, 1_150_267, 1_718_496], [-83_353, 1_316_973, 1_885_202]),
            ("cmti10", 101, [0, 1_171_352, 1_724_909], [-81_194, 1_333_741, 1_887_298]),
            ("cmti12", 101, [0, 1_188_742, 1_730_148], [-79_430, 1_347_603, 1_889_009]),
            ("cmbxti10", 101, [0, 1_044_215, 1_686_462], [-93_903, 1_232_020, 1_874_267])
        ]
        for (face, code, normal, adjusted) in cases {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=\#(face) at 12pt \test
            \hsize=30pt \spaceskip=3pt plus 30pt minus 2pt \parfillskip=0pt \parindent=0pt
            \lpcode\font65=\#(code) \rpcode\test46=\#(code*2)
            \pdfprotrudechars=0 \noindent A B.\par
            \pdfprotrudechars=1 \noindent A B.\par
            \pdfprotrudechars=2 \noindent A B.\par
            \end{document}
            """#
            let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                            fontProfile: .computerModern, engineProfile: profile)
                let lines = rows(doc)
                let origin = try XCTUnwrap(lines.first?.first)
                XCTAssertEqual(lines.map { $0.map { $0 - origin } }, [normal, adjusted, adjusted], face)
            }
        }
    }

    func testScaledSansThroughNFSSRetainsItsPhysicalSlotsAndAdvances() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \fontsize{10.95}{14}\selectfont\sffamily\bfseries
        \hsize=30pt \spaceskip=3pt plus 30pt minus 2pt \parfillskip=0pt \parindent=0pt
        \lpcode\font65=101 \rpcode\font46=202
        \pdfprotrudechars=0 \noindent A B.\par
        \pdfprotrudechars=2 \noindent A B.\par
        \end{document}
        """#
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "cmssbx10", count: 6))
        XCTAssertEqual(runs.map(\.texSlot), [65, 66, 46, 65, 66, 46])
        XCTAssertEqual(runs.map(\.advanceSP), [526256, 526256, 219273, 526256, 526256, 219273])
        let origin = try XCTUnwrap(runs.first?.xSP)
        XCTAssertEqual(runs.map { $0.xSP - origin }, [0, 1220551, 1746807, -79728, 1380007, 1906263])
    }

    func testMarginKernConversionsFollowTheLineThroughSplitCopyAndResize() throws {
        // pdfTeX reports the negative kern widths as dimensions. The
        // outer hbox around a line does not inherit its inner margin nodes.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for fill in ["0pt", "0pt plus 1fil", "3pt", "0pt minus 1pt"] {
                let source = #"""
                \documentclass{probe}\begin{document}
                \let\L\leftmarginkern\let\R\rightmarginkern
                \ifpdfprimitive\leftmarginkern\else\bad\fi
                \ifpdfprimitive\rightmarginkern\else\bad\fi
                \def\showboth#1{\edef\Result{PFX:\L#1/\R#1}\typeout{\Result}}
                \hsize=110pt \parindent=0pt \leftskip=3pt \rightskip=2pt \parfillskip=\#(fill)
                \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
                \setbox8=\vbox{\noindent A B.\par}
                \splittopskip=0pt \setbox8=\vsplit8 to14pt
                \setbox8=\vbox{\unvbox8\global\setbox9=\lastbox}
                \pdfprotrudechars=0 \lpcode\font65=0 \rpcode\font46=0
                \showboth9\setbox6=\copy9\showboth6
                \dimen0=\L9\relax\dimen2=\R9\relax
                \typeout{PFX:\number\dimen0/\number\dimen2}
                \wd6=20pt \showboth6
                \setbox4=\hbox{\copy6}\showboth4
                \box9\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": t1Probe],
                                            fontProfile: .computerModern, engineProfile: profile)
                let right = fill == "0pt" ? "-2.0pt" : "0pt"
                let dimensions = "PFX:-1.25pt/" + right
                let integers = fill == "0pt" ? "PFX:-81920/-131072" : "PFX:-81920/0"
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               [dimensions, dimensions, integers, dimensions, "PFX:0pt/0pt"], fill)
            }
        }
    }

    func testMarginKernScanDistinguishesFinalFillAndRightSkip() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \hsize=95pt \parindent=0pt \spaceskip=3pt plus 180pt minus 8pt
        \lpcode\font65=-42 \rpcode\font46=-26 \pdfprotrudechars=2
        \setbox9=\vbox{\parfillskip=0pt plus 1fil \leftskip=3pt \rightskip=2pt
          \noindent A B.\break A B.\par
          \global\setbox4=\lastbox\unskip\unpenalty\global\setbox6=\lastbox}
        \def\K#1{\typeout{PFX:\leftmarginkern#1/\rightmarginkern#1}}
        \K6\K4\box6\box4\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": t1Probe],
                                    fontProfile: .computerModern, engineProfile: .pdfTeX)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:0.42pt/0.26pt", "PFX:0.42pt/0pt"])
    }

    func testMarginKernRequiresAHorizontalBoxAndPdfTeXPrimitives() throws {
        for op in [#"\leftmarginkern"#, #"\rightmarginkern"#] {
            for setup in ["", #"\setbox9=\vbox{}"#, #"\setbox9=\vbox{\noindent A\par}"#,
                          #"\setbox9=\vtop{\hbox{A}}"#] {
                let input = setup + #"\edef\result{\#(op)9}X\bye"#
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                                       fontProfile: .computerModern, engineProfile: .dvi)) {
                    XCTAssertTrue(String(describing: $0).contains("nonvoid horizontal box"), "\($0)")
                }
            }
            let check = #"\ifdefined\#(op)\bad\fi X\bye"#
            _ = try Baren.compile(entry: "main.tex", files: ["main.tex": check],
                                  fontProfile: .computerModern, engineProfile: .pTeX)
        }
    }

    func testPackedParagraphAppliesMarginKernsOnceOnCopyAndMove() throws {
        // The latex DVI puts every A at 8721745 sp, 77774 sp left of the
        // neutral origin, including both rows in each reused vertical box.
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for box in ["vbox", "vtop"] {
            for level in [1, 2] {
                let source = #"""
                \documentclass{probe}\begin{document}
                \font\test=cmss12 at 12pt \test
                \hsize=30pt \spaceskip=3pt plus 30pt minus 2pt \parfillskip=0pt \parindent=0pt
                \lpcode\font65=101 \rpcode\font46=202
                \pdfprotrudechars=\#(level)
                \setbox8=\csname \#(box)\endcsname{\noindent A B.\par\noindent A B.\par}
                \typeout{MT:box=\number\wd8/\number\ht8/\number\dp8}
                \copy8\kern2pt\box8
                \noindent A B.\par
                \pdfprotrudechars=0 \noindent A B.\par
                \end{document}
                """#
                let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                            fontProfile: .computerModern, engineProfile: .dvi)
                let expected = box == "vbox" ? "MT:box=1966080/1332564/0" : "MT:box=1966080/546132/786432"
                XCTAssertTrue(doc.messages.contains(expected), "\(box) \(doc.messages)")
                let lines = rows(doc)
                let origin = try XCTUnwrap(lines.last?.first)
                XCTAssertEqual(lines.count, 6)
                XCTAssertEqual(lines.dropLast().map { $0.map { $0 - origin } },
                               Array(repeating: [-77774, 1396645, 1907728], count: 5))
            }
        }
    }

    func testKernsBesideGlueMoveOnlyUnbrokenText() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func run(_ separator: String, narrow: Bool, expand: Bool) throws -> [Int64] {
            let measure = narrow ? #"\hsize=10pt \rightskip=0pt plus 1fil"# : #"\hsize=15pt"#
            let expansion = expand ? #"\pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2"# : ""
            let source = #"""
            \documentclass{probe}\begin{document}
            \#(measure) \parindent=0pt \spaceskip=3pt plus 4pt minus 1pt
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2 \#(expansion)\relax
            \noindent A.\#(separator)A. A. A.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            let letters = runs.filter { $0.text == "A" }
            XCTAssertEqual(Set(letters.map(\.ySP)).count, narrow ? 4 : 2, separator)
            return letters.map { $0.xSP - origin }
        }
        // LaTeX DVI offsets, with and without shrink at the chosen break.
        for (separator, plain, expanded) in [
            (#"\hskip4pt\kern-0.36pt "#, 830197, 816726),
            (#"\kern0pt\hskip2.5pt "#, 755486, 742015)
        ] as [(String, Int64, Int64)] {
            XCTAssertEqual(try run(separator, narrow: false, expand: false), [-81920, plain, -81920, 722718])
            XCTAssertEqual(try run(separator, narrow: false, expand: true), [-81920, expanded, -81920, 709247])
            XCTAssertEqual(try run(separator, narrow: true, expand: true), Array(repeating: -81920, count: 4))
        }
        XCTAssertEqual(try run(#"\kern0pt\hskip2pt\unskip "#, narrow: false, expand: true),
                       [-81920, 578175, -81920, 709247])
        XCTAssertThrowsError(try run(#"\kern1pt\hskip2.5pt "#, narrow: false, expand: true)) {
            XCTAssertTrue(String(describing: $0).contains("ordinary paragraph material"), String(describing: $0))
        }
    }

    func testFiniteStretchExposesTheLastKernKeptBeforeABreak() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func run(_ separator: String) throws -> [Int64] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \hsize=25pt \parindent=0pt \spaceskip=3pt plus 15pt minus 1pt
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
            \noindent A A.\#(separator)A A.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            return runs.filter { $0.text == "A" }.map { $0.xSP - origin }
        }
        // The first 1pt kern survives the break and prevents the
        // preceding period from protruding. The second kern disappears.
        XCTAssertEqual(try run(#"\kern1pt\kern0pt\hskip2pt "#), [-81920, 885827, -81920, 606209])
        for separator in [#"\hskip4pt\kern-.36pt "#, #"\kern0pt\hskip2.5pt "#] {
            XCTAssertEqual(try run(separator), [-81920, 1082435, -81920, 606209])
        }
        XCTAssertThrowsError(try run(#"\hskip4pt\kern1pt\penalty0 "#)) {
            XCTAssertTrue(String(describing: $0).contains("ordinary roman paragraph material"), String(describing: $0))
        }
    }

    func testAdjacentNoBreaksPreserveProtrusionAndTheFollowingGlue() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for penalty in [#"\nobreak"#, #"\nobreak\nobreak"#, #"\penalty10000\penalty10007"#] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \hsize=15pt \parindent=0pt \spaceskip=3pt plus 4pt minus 1pt
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
            \noindent A.\#(penalty)\hskip2.5pt A. A. A.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            XCTAssertEqual(rows(doc).map(\.count), [4, 4, 1], penalty)
            XCTAssertEqual(runs.filter { $0.text == "A" }.map { $0.xSP - origin },
                           [-81920, 742015, -81920, 709247], penalty)
        }
    }

    func testFixedRunInSkipBeforeANonbreakingSpaceAndNewline() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (measure, gap, counts) in [(160, #"\hskip 1em"#, [11, 27, 1]),
                                       (160, #"\kern0pt\hskip 1em"#, [11, 27, 1]),
                                       (75, #"\hskip 1em"#, [11, 16, 11, 1]),
                                       (75, #"\kern0pt\hskip 1em"#, [11, 16, 11, 1])] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1
            \hsize=\#(measure)pt \parindent=0pt
            \noindent A short title\#(gap)~\\
            A first line. A short second line.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let lines = rows(doc)
            // Offsets from the unprotruded X in LaTeX DVI.
            let origin = try XCTUnwrap(lines.last?.first)
            XCTAssertEqual(lines.map(\.count), counts)
            XCTAssertEqual(lines.prefix(2).compactMap(\.first).map { $0 - origin }, [-81920, -81920])
            XCTAssertEqual(try XCTUnwrap(lines.first?.last) - origin, 3182143)
        }
    }

    func testRunInSkipDoesNotCreateAnEmptyLineOrAKernBreakpoint() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        // At 55pt the title fits, but title plus 1em does not. A
        // candidate containing only the discarded nodes must not get
        // a perfect score from the fill and produce an extra line.
        for gap in [#"\hskip 1em"#, #"\kern0pt\hskip 1em"#, #"\kern 1em"#, #"\kern1pt\hskip 1em"#] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1
            \hsize=55pt \parindent=0pt
            \noindent A short title\#(gap)~\\
            A first line. A short second line.\par
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                let reason = String(describing: $0)
                let expected = gap == #"\hskip 1em"# || gap == #"\kern0pt\hskip 1em"# ? "inputOutsideProfile"
                    : (gap == #"\kern 1em"# ? "Margin protrusion" : "Font expansion requires ordinary paragraph material")
                XCTAssertTrue(reason.contains(expected), "\(gap) \(reason)")
            }
        }
    }

    func testNoBreakPlaceholdersCannotHideOtherBreakMaterial() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for tail in [#"\nobreak\nobreak\hfil\break A."#, #"\nobreak\nobreak"#,
                     #"\nobreak\hskip0pt\nobreak A."#] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \lpcode\font65=125 \pdfprotrudechars=2
            \noindent A.\#(tail)\par
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                                   fontProfile: .computerModern, engineProfile: .dvi), tail) {
                XCTAssertTrue(String(describing: $0).contains("ordinary roman paragraph material"), String(describing: $0))
            }
        }
    }

    func testEmptyForcedLineKeepsItsBaselineWithoutProjectingAdjacentGlyphs() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        // Reference LaTeX DVI distances. The space in ~ is discarded, but
        // TeX keeps the break penalty and packs the intervening empty line.
        let examples = [(#"\\[-10pt] ~\\"#, 917504, 2, 2), (#"\\ ~\\"#, 1572864, 2, 2),
                        (#"\\ ~\\ ~\\"#, 2359296, 2, 2), (#"\\ ~\\[2pt]"#, 1703936, 2, 2),
                        (#"\\ ~\\"#, 1572864, 0, 2), (#"\\ ~\\"#, 1572864, 2, 0)]
        for (br, distance, protrusion, expansion) in examples {
            let source = #"""
            \documentclass{probe}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=\#(protrusion) \pdfadjustspacing=\#(expansion)
            \pretolerance=-1 \hsize=160pt \parindent=0pt
            \noindent A short title. \#(br)
            A new line. A final line.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let runs = doc.pages.flatMap(\.runs)
            let left = runs.filter { $0.text == "A" }.prefix(2)
            let anchor = try XCTUnwrap(runs.last)
            let x: Int64 = protrusion > 0 ? -81920 : 0
            XCTAssertEqual(left.map { $0.xSP - anchor.xSP }, [x, x], br)
            let top = try XCTUnwrap(left.first)
            let bottom = try XCTUnwrap(left.last)
            XCTAssertEqual(bottom.ySP - top.ySP, Int64(distance), br)
        }
    }

    func testForcedBreakKeepsOnlyTheExposedMarginGlyphs() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        // Offsets in the LaTeX DVI. The fill leaves the space at its
        // natural width even when the next line uses expanded glyphs.
        for level in [1, 2, 3] {
            let setup = level == 3
                ? #"\pdfprotrudechars=2 \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2"#
                : "\\pdfprotrudechars=\(level)"
            func run(_ separator: String) throws -> [[Int64]] {
                let source = #"""
                \documentclass{probe}\begin{document}
                \hsize=36pt \spaceskip=3pt plus 40pt minus 10pt \parfillskip=0pt \parindent=0pt
                \lpcode\font65=125 \rpcode\font46=200
                \#(setup)
                \noindent A B.\#(separator)A B.\par
                \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent A\par
                \end{document}
                """#
                let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                            fontProfile: .computerModern, engineProfile: .dvi)
                let lines = rows(doc)
                let origin = try XCTUnwrap(lines.last?.first)
                return lines.dropLast().map { $0.map { $0 - origin } }
            }
            let filled: [Int64] = [-81_920, 606_209, 1_070_424]
            let full: [Int64] = level == 3 ? [-81_920, 1_831_183, 2_304_682] : [-81_920, 1_844_108, 2_308_323]
            XCTAssertEqual(try run(#"\penalty10000\hfil\penalty-10000 "#), [filled, full])
            XCTAssertEqual(try run(#"\penalty-10000 "#), [full, full])
            for unsupported in [#"\penalty0\penalty-10000 "#, #"\penalty-10000\penalty0 "#,
                                #"\penalty10000\hskip0pt\penalty-10000 "#,
                                #"-\penalty-10000 "#, #"\discretionary{}{}{}\penalty-10000 "#] {
                XCTAssertThrowsError(try run(unsupported)) {
                    XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\($0)")
                }
            }
        }
    }

    func testMovedLinesKeepTheirPackedProtrusion() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (take, move, count) in [
            (#"\global\setbox2=\lastbox"#, #"\box2"#, 1),
            ("", #"\unvbox8"#, 2),
            ("", #"\setbox2=\vsplit8 to12pt\box2\box8"#, 2)
        ] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=cmss12 at12pt \test
            \hsize=30pt \spaceskip=3pt plus 30pt minus 2pt \parfillskip=0pt \parindent=0pt
            \lpcode\font65=101 \rpcode\font46=202 \pdfprotrudechars=2
            \setbox8=\vbox{\noindent A B.\par\noindent A B.\par\#(take)}\#(move)
            \pdfprotrudechars=0 \noindent A B.\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let lines = rows(doc)
            let origin = try XCTUnwrap(lines.last?.first)
            XCTAssertEqual(lines.dropLast().map { $0.map { $0 - origin } },
                           Array(repeating: [-77774, 1396645, 1907728], count: count), move)
        }
    }

    func testLiteralHyphensAndPenaltiesKeepFixedGlyphEdges() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func positions(_ text: String, _ face: String = "cmr10", level: Int = 2) throws -> [[Int64]] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=\#(face) at 10pt \test
            \hsize=21pt \spaceskip=3pt plus 6pt minus 1pt \rightskip=0pt plus 1fil
            \parfillskip=0pt \parindent=0pt
            \lpcode\font65=100 \rpcode\font45=200 \rpcode\font46=150 \rpcode\font44=100 \lpcode\font66=85
            \pdfprotrudechars=\#(level) \noindent \#(text)\par
            \pdfprotrudechars=0 \noindent A\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let lines = rows(doc)
            let origin = try XCTUnwrap(lines.last?.first)
            return lines.dropLast().map { $0.map { $0 - origin } }
        }
        // Coordinates relative to the unadjusted origin in latex's DVI.
        XCTAssertEqual(try positions("A-B-A B."), [
            [-65536, 425985, 644438, 1108653], [-65536], [-55706, 408509]
        ])
        XCTAssertEqual(try positions(#"A\discretionary{}{}{}B C."#), [
            [-65536, 425985], [0, 473316]
        ])
        XCTAssertEqual(try positions(#"A,\penalty10000 B."#, "cmssbx10"), [
            [-72090, 408510, 608760, 1089360]
        ])
        XCTAssertEqual(try positions(#"A\penalty50 B."#), [[-65536, 425985, 890200]])
        XCTAssertEqual(try positions("A- B.", level: 0), [[0, 491521], [0, 464215]])
        XCTAssertEqual(try positions("A- B.", level: 1), [[-65536, 425985], [-55706, 408509]])
        XCTAssertEqual(try positions("A- B."), [[-65536, 425985, 828300, 1292515]])
        XCTAssertEqual(try positions(#"A- \hskip2pt\nobreak B."#), [[-65536, 425985], [-55706, 408509]])
        XCTAssertEqual(try positions("A- B- B."), [[-65536, 425985], [-55706, 408509, 823570, 1287785]])
        XCTAssertEqual(try positions(#"A- \nobreak\ B."#), [[-65536, 425985], [-55706, 408509]])
        // A space before a finite penalty and a penalty directly
        // following the discretionary remain outside this profile.
        for text in [#"A, \penalty50 B."#, #"A-\nobreak\ B."#] {
            XCTAssertThrowsError(try positions(text)) {
                XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\(text): \($0)")
            }
        }
    }

    func testColorAndVerticalAdjustmentsStayInExpandedLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dist = try ReferenceTeX.current.distribution()
        // Offsets from the left margin in the original latex DVI. The color
        // operations surround the edge glyphs. The skip follows line one.
        for (level, expected) in [(0, [Int64(-81_920), 926_604, 1_390_819]),
                                  (2, [Int64(-81_920), 913_679, 1_387_178])] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\usepackage{xcolor}
            \begin{document}
            \hsize=22pt \parfillskip=0pt \spaceskip=3pt plus 10pt minus 2pt \parindent=0pt
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=\#(level)
            \noindent\textcolor{blue}{A}\vadjust{\vskip2pt} B\textcolor{red}{.}\par
            \noindent X Z.\par
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let result = try Baren.compileProject(entry: "main.tex", root: root, texmf: dist,
                    fontProfile: .computerModern, engineProfile: profile)
                let runs = try XCTUnwrap(result.document.pages.first).runs
                guard runs.count == 6 else { return XCTFail("Missing material in colored paragraph") }
                XCTAssertEqual(runs.map(\.text).joined(), "AB.XZ.")
                XCTAssertEqual(runs.map(\.fillRGB), [0x0000ff, 0, 0xff0000, 0, 0, 0])
                XCTAssertEqual(runs.prefix(3).map { $0.xSP - runs[3].xSP }, expected)
                XCTAssertEqual(runs[3].ySP - runs[0].ySP, 14 * 65536)
                XCTAssertEqual(runs.prefix(3).map { $0.horizontalPermille ?? 1000 },
                               Array(repeating: level == 0 ? 1000 : 1020, count: 3))
            }
        }
    }

    func testNestedColorRestoresAfterAnExpandedLineBreak() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dist = try ReferenceTeX.current.distribution()
        let source = #"""
        \documentclass{article}\pagestyle{empty}\usepackage{xcolor}
        \begin{document}
        \hsize=22pt \parfillskip=0pt \spaceskip=3pt plus 10pt minus 2pt \parindent=0pt
        \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
        \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2
        \noindent\textcolor{blue}{A B. \textcolor{red}{A} B.}\par
        \noindent X Z.\par
        \end{document}
        """#
        let url = root.appendingPathComponent("main.tex")
        try source.write(to: url, atomically: true, encoding: .utf8)
        let doc = try Baren.compileProject(entry: "main.tex", root: root, texmf: dist,
            fontProfile: .computerModern, engineProfile: .dvi).document
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.fillRGB), [255, 255, 255, 0xff0000, 255, 255, 0, 0, 0])
        let lines = rows(doc)
        guard lines.count == 3, let origin = lines[2].first else { return XCTFail("Expected three lines") }
        for line in lines.prefix(2) {
            XCTAssertEqual(line.map { $0 - origin }, [-81_920, 913_679, 1_387_178])
        }
        let writing = source.replacingOccurrences(of: "A B.", with: #"A\write16{PFX:first} B."#)
        try writing.write(to: url, atomically: true, encoding: .utf8)
        let written = try Baren.compileProject(entry: "main.tex", root: root, texmf: dist,
            fontProfile: .computerModern, engineProfile: .dvi).document
        XCTAssertEqual(rows(written), lines)
        XCTAssertEqual(written.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:first"])
    }

    func testProtrusionDoesNotDescendIntoVerticalBoxes() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func positions(_ body: String, top: Bool = false) throws -> [[Int64]] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=cmss12 at12pt \test
            \hsize=30pt \spaceskip=3pt plus 30pt minus 2pt \parfillskip=0pt \parindent=0pt
            \lpcode\font65=101 \rpcode\font46=202 \pdfprotrudechars=2
            \setbox8=\#(top ? #"\vtop"# : #"\vbox"#){\noindent A B.\par}
            \setbox9=\#(top ? #"\vtop"# : #"\vbox"#){\hsize=40pt \#(body)}\box9
            \pdfprotrudechars=0 \noindent A B.\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let lines = rows(doc)
            let origin = try XCTUnwrap(lines.last?.first)
            return lines.dropLast().map { $0.map { $0 - origin } }
        }
        let adjusted: [Int64] = [-77774, 1396645, 1907728]
        XCTAssertEqual(try positions(#"\noindent\copy8\par\noindent\box8\par"#), [adjusted, adjusted])
        XCTAssertEqual(try positions(#"\noindent\hbox{}\nobreak\box8\par"#), [adjusted])
        XCTAssertEqual(try positions(#"\parindent=4pt \leavevmode\box8\par"#), [adjusted.map { $0 + 4*65536 }])
        for top in [false, true] {
            XCTAssertEqual(try positions(#"\noindent\hbox{\box8}\par"#, top: top), [adjusted])
            XCTAssertEqual(try positions(#"\setbox7=\hbox{\box8}\noindent\unhbox7\par"#, top: top), [adjusted])
            XCTAssertEqual(try positions(#"\noindent\box8\setbox7=\lastbox\box7\par"#, top: top), [adjusted])
        }
        // Neither edge may take a second correction from the inner line,
        // even when a horizontal wrapper surrounds both nodes.
        let after: [Int64] = [-77_774, 353_260, 1_827_679, 2_338_762]
        XCTAssertEqual(try positions(#"\noindent\vbox{}A\par"#), [[0]])
        XCTAssertEqual(try positions(#"\noindent\hbox{\vtop{}A}\par"#), [[0]])
        XCTAssertEqual(try positions(#"\noindent\vtop{\hbox{A}\hbox{B.}}A\par"#).first?.first, 0)
        for top in [false, true] {
            for body in [#"\noindent\hbox{A}\box8\par"#, #"\noindent\hbox{A\box8}\par"#] {
                XCTAssertEqual(try positions(body, top: top), [after])
            }
            for body in [#"\noindent\box8 A\par"#, #"\noindent\hbox{\box8 A}\par"#] {
                XCTAssertEqual(try positions(body, top: top), [adjusted + [1_966_080]])
            }
        }
        for mixed in [#"\noindent\hfil\box8\hfil A\par"#,
                      #"\noindent\xleaders\hbox{A}\hfil\box8\par"#] {
            XCTAssertThrowsError(try positions(mixed)) {
                XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\(mixed): \($0)")
            }
        }
    }

    func testOnlyUnpackedTextExpandsNextToAVerticalBox() throws {
        // Original latex DVI at a 36pt measure. No letter inside the
        // vertical list or its horizontal wrapper has an expanded font.
        let cases: [(String, [Int64], [Int64?])] = [
            (#"\box8 A B."#, [0, 473_316, 655_361, 1_831_183, 2_304_682], [nil, nil, 1020, 1020, 1020]),
            (#"A B.\box8"#, [-81_920, 1_044_750, 1_518_249, 1_703_935, 2_177_251], [1020, 1020, 1020, nil, nil]),
            (#"\hbox{\box8 A} B."#, [0, 473_316, 655_361, 1_831_183, 2_304_682], [nil, nil, nil, 1020, 1020]),
            (#"A \hbox{B.\box8}"#, [-81_920, 1_057_675, 1_521_890, 1_703_935, 2_177_251], [1020, nil, nil, nil, nil])
        ]
        for (body, expected, rates) in cases {
            let source = #"""
            \documentclass{probe}\begin{document}
            \hsize=36pt \spaceskip=3pt plus 40pt minus 10pt \parfillskip=0pt \parindent=0pt
            \setbox8=\vbox{\hbox{C.}}
            \lpcode\font65=125 \rpcode\font46=200 \lpcode\font67=300
            \pdfprotrudechars=2 \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
            \noindent \#(body)\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": t1Probe],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = try XCTUnwrap(doc.pages.first).runs
                let origin = try XCTUnwrap(runs.last).xSP
                XCTAssertEqual(runs.dropLast().map { $0.xSP - origin }, expected, body)
                XCTAssertEqual(runs.dropLast().map(\.horizontalPermille), rates, body)
            }
        }
    }

    func testSingleMathSymbolsKeepTheirOwnAdvanceInExpandedText() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func run(_ text: String, _ profile: BarenEngineProfile) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
            \hsize=30pt \spaceskip=3pt plus10pt minus 1pt \parfillskip=0pt \parindent=0pt
            \noindent \#(text)\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            return try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                     fontProfile: .computerModern, engineProfile: profile)
        }
        // latex emits cmr10+20 for the text, but unexpanded cmsy10
        // even when the math symbol sits on the boundary of the line.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (text, positions) in [
                (#"A\nobreak\ $\cdot$ B."#, [-81920, 837677, 1437967, 1911466]),
                (#"$\cdot$ A."#, [0, 1410115, 1911466]),
                (#"A $\cdot$"#, [-81920, 1784035]),
                (#"A$\pm$B."#, [-81920, 419431, 929157, 1402656])
            ] as [(String, [Int64])] {
                let runs = try run(text, profile).pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                XCTAssertEqual(runs.dropLast().map { $0.xSP - origin }, positions, text)
                let symbol = try XCTUnwrap(runs.first { $0.texFont == "cmsy10" })
                XCTAssertNil(symbol.horizontalPermille)
                XCTAssertEqual(symbol.texSlot, text.contains(#"\pm"#) ? 6 : 1)
                XCTAssertTrue(runs.dropLast().filter { $0.texFont == "cmr10" }.allSatisfy { $0.horizontalPermille == 1020 })
            }
            // A math-on/off width next to glue can be retained in the
            // leading material. This symbol still owns just its advance.
            let surrounded = try run(#"A \mathsurround=1pt $\cdot$ B."#, profile).pages.flatMap(\.runs)
            let origin = try XCTUnwrap(surrounded.last?.xSP)
            XCTAssertEqual(surrounded.dropLast().map { $0.xSP - origin }, [-81920, 837598, 1437967, 1911466])
            for size in ["5", "7", "10", "10.95", "12"] {
                let setup = #"\fontsize{\#(size)}{12}\selectfont\setbox8=\hbox{$\cdot$}"#
                let expansion = #"\pdffontexpand\textfont2 20 20 1 autoexpand\relax"#
                XCTAssertThrowsError(try run(setup + expansion + #"$\cdot$ A."#, profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Font expansion of math symbols"), "\($0)")
                }
            }
            XCTAssertThrowsError(try run(#"\rpcode\textfont2 1=200 $\cdot$ A."#, profile)) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported font selector for margin protrusion code"), "\($0)")
            }
            for text in [#"A $\cdot\cdot$ B."#, #"A $\cdot^2$ B."#, #"A $\alpha$ B."#, #"A$\alpha$V"#] {
                let runs = try run(text, profile).pages.flatMap(\.runs)
                XCTAssertTrue(runs.contains { $0.role == "math" }, text)
            }
            XCTAssertThrowsError(try run(#"A $x2$ B."#, profile)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion of math symbols"), "\($0)")
            }
            for (text, offsets) in [
                (#"A $\displaystyle\sum_i$"#, [-81920, 1019447, 1400054]),
                (#"A $\sum\limits_i$"#, [-81920, 1274309, 1527485]),
                (#"A $\sum_i$"#, [-81920, 1056121, 1747892])
            ] as [(String, [Int64])] {
                let runs = try run(text, profile).pages.flatMap(\.runs)
                let origin = try XCTUnwrap(runs.last?.xSP)
                XCTAssertEqual(runs.dropLast().map { $0.xSP - origin }, offsets, text)
            }
            for text in [#"A $\kern2pt\cdot$ B."#, #"A \mathsurround=1pt $\cdot$B."#,
                         #"A $\mathop{x}\limits^i$"#, #"A $x\penalty1 y$"#, #"A $\hbox{x}$"#,
                         #"A $\sqrt[3]{2}$"#, #"A $ {}^2$"#] {
                XCTAssertThrowsError(try run(text, profile), text) {
                    XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
                }
            }
        }
    }

    func testOrdinaryInlineMathUsesTheActualProtrudingEdge() throws {
        // DVI positions relative to the following X. In x_2^2, neither
        // digit is at the edge of the line: both sit in one vertical box.
        let cases: [(String, [Int64])] = [
            (#"A $\cdot^2$"#, [-81920, 2577338, 2759383]),
            (#"A $m/sec^2$"#, [-81920, 960323, 1535738, 1863419, 2170619, 2475772, 2759383]),
            (#"A $x^{22}$"#, [-81920, 2123592, 2498148, 2759383]),
            (#"A $x_2^2$"#, [-81920, 2215025, 2589581, 2589581]),
            (#"$\mathbf{x}_{mi}$ A."#, [-113049, 284716, 749767, 2383324, 2828970]),
            (#"A $12$"#, [-81920, 2372401, 2700082])
        ]
        for (text, offsets) in cases {
            try checkInlineMath(text, width: 44, offsets: offsets)
        }
    }

    func testAdjustedMathGlueInsideTheLineAndAtTheBreak() throws {
        // DVI coordinates relative to X on the following line. The glue
        // after a chosen binary or relation penalty does not move line two.
        try checkInlineMath(#"A $x+y$"#, width: 42, offsets: [-81920, 1140036, 1706277, 2407688])
        try checkInlineMath(#"A $x+y$ B."#, width: 38, offsets: [-81920, 504813, 940542, 1511441, 2014866, 2443036])
        try checkInlineMath(#"A$x+y$B."#, width: 22, offsets: [-81920, 363726, 932066, 0, 344824, 790470],
                            baselines: [-1572864, -1572864, -1572864, -786432, -786432, -786432])
        try checkInlineMath(#"A $\mathbf{x}_{mi}\in X$"#, width: 42,
                            offsets: [-81920, 970999, 1368764, 1833815, 2315604, 0],
                            baselines: [-1572864, -1572864, -1474561, -1474561, -1572864, -786432])
        try checkInlineMath(#"A $1+2=3$ B."#, width: 38, offsets: [-81920, 1437634, 1980642, 0, 547268, 1276580, 1990108, 2435754])
        // Both the break after + and the pattern break after "hy" are
        // selected. The 2 starts with its own negative left margin kern.
        try checkInlineMath(#"A $x+2$ hyphenation."#, width: 36,
                            offsets: [-81920, 1456136, 2047489, -129106, 1482860, 1828235, 2136474,
                                      0, 331831, 663662, 949108, 1280939, 1589578, 1821503, 1974930, 2296057, 2627888],
                            codes: #"\rpcode\font43=302 \rpcode\font61=100 \lpcode\font50=197"#)
        // Automatic italic correction is a normal kern in pdfTeX. It does
        // not block the right protrusion of the preceding roman glyph.
        try checkInlineMath(#"A $\mathrm{f}$"#, width: 44, offsets: [-81920, 2960042])
    }

    func testMathVerticalBoxesHideTheirContentsFromTheLineEdges() throws {
        // The script digit 2 has a nonzero rpcode in both cmr7 and
        // cmr10. Only an exposed character should change the line width.
        try checkInlineMath(#"A $\frac{44}{12}$"#, width: 44, offsets: [-81920, 2282471, 2543706, 2282471, 2543706])
        try checkInlineMath(#"$\frac{12}{12}$ A."#, width: 44, offsets: [78643, 339878, 78643, 339878, 2383324, 2828970],
                            codes: #"\lpcode\smallroman49=275"#)
        try checkInlineMath(#"$\sqrt{2}$ A."#, width: 44, offsets: [0, 546135, 2383324, 2828970])
        try checkInlineMath(#"$\sqrt{\sum_m p_m}$ A."#, width: 44,
                            offsets: [0, 655361, 1347132, 1954175, 2283903, 2912794, 3340964])
        try checkInlineMath(#"$\mathbf{x}_1^2$ A."#, width: 44, offsets: [-113049, 284716, 284716, 2383324, 2828970])
        try checkInlineMath(#"A $\frac{12}{12}2$"#, width: 44,
                            offsets: [-81920, 2098969, 2360204, 2098969, 2360204, 2700082])
        try checkInlineMath(#"$1\frac{12}{12}$ A."#, width: 44,
                            offsets: [-78643, 327681, 588916, 327681, 588916, 2383324, 2828970])
        try checkInlineMath(#"A $\frac{12}{12}^2$"#, width: 44,
                            offsets: [-81920, 2158270, 2419505, 2158270, 2419505, 2759383])
        try checkInlineMath(#"A $\overline{12}$"#, width: 44, offsets: [-81920, 2228222, 2555903])
        try checkInlineMath(#"$\underline{12}$ A."#, width: 44, offsets: [0, 327681, 2383324, 2828970])
        try checkInlineMath(#"A $\sqrt{2}$"#, width: 44, offsets: [-81920, 2009768, 2555903])
        try checkInlineMath(#"A $\Re^{p_m}$"#, width: 44, offsets: [-81920, 1672170, 2145486, 2415648])
        try checkInlineMath(#"A $x^{x_2^2}$"#, width: 44, offsets: [-81920, 1923296, 2297852, 2595040, 2595040])
        try checkInlineMath(#"A $x_{\frac{1}{2}}$"#, width: 44, offsets: [-81920, 2095966, 2549165, 2549165])
    }

    func testLigatureAtEitherLineEdgeChangesExpansionScoring() throws {
        // Original latex and pdflatex, cmr10. The signed lpcode of the fi
        // matters even on the right, independently of its fixed rpcode.
        let probes: [(text: String, slot: Int, code: Int, width: Int, weight: Int, counts: [Int], x: [Int64])] = [
            ("--A B C --A B C --A B C", 123, 125, 24, 1000, [4, 3, 3, 3], [-81920, 239207, 720767, 1175567]),
            ("A Bfi C A Bfi C A Bfi C", 12, -100, 47, 1000, [5, 6, 2], [0, 751257, 1224756, 1846153, 2578841]),
            ("A Bfi C A Bfi C A Bfi C", 12, -100, 47, 0, [7, 6], [0, 495222, 950153, 1327891, 1805271, 2300493, 2755424]),
            ("A B-- C --A B-- C --A B-- C", 123, 125, 22, 1000, [3, 3, 3, 4, 2], [0, 673380, 1146879])
        ]
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for test in probes {
                for threshold in [100, -1] {
                    let source = #"""
                    \documentclass{probe}\pagestyle{empty}\begin{document}
                    \font\F=cmr10\F\pdffontexpand\F 20 20 1 autoexpand\relax
                    \pdfadjustspacing=2 \pdfprotrudechars=2
                    \lpcode\F\#(test.slot)=\#(test.code) \rpcode\F\#(test.slot)=60 \efcode\F\#(test.slot)=\#(test.weight)
                    \hsize=\#(test.width)pt \spaceskip=2pt plus 2pt minus 2pt\parindent=0pt
                    \pretolerance=\#(threshold) \tolerance=10000
                    \noindent \#(test.text).\par
                    \end{document}
                    """#
                    let doc = try Baren.compile(entry: "main.tex", files: ["probe.cls": cl, "main.tex": source],
                                                fontProfile: .computerModern, engineProfile: profile)
                    let lines = rows(doc)
                    XCTAssertEqual(lines.map(\.count), test.counts, source)
                    let origin = try XCTUnwrap(lines.last?.first)
                    XCTAssertEqual(lines.first?.map { $0 - origin }, test.x, source)
                }
            }
        }
    }

    func testHyphenatedSuffixStartingWithALigatureUsesItsOwnAllowance() throws {
        // Original latex / pdflatex, offsets relative to X. In the first
        // paragraph "fine C." shrinks 20 per mille; in the second "file B"
        // stretches 20 per mille. The selected spelling starts with slot 12.
        let cases: [(String, String, Int, Int, [[Int64]], Int64)] = [
            ("de-fine", "A define B define C.", 23, 125, [
                [0, 626523, 993526, 1287127], [-81920, 289452, 660824],
                [0, 616038, 987410, 1284506], [-81920, 274888, 631696, 917142, 1380992], [0]
            ], 980),
            ("pro-file", "A profile B profile C.", 26, -100, [
                [0, 560368, 917176, 1168725, 1489852], [65536, 436908, 622594, 1230437],
                [0, 371372, 633189, 967424], [65536, 429626, 611671, 1034014, 1507330], [0]
            ], 1020)
        ]
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (cuts, text, width, code, expected, rate) in cases {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\begin{document}
                \font\F=cmr10\F\pdffontexpand\F 20 20 1 autoexpand\relax
                \pdfadjustspacing=2 \pdfprotrudechars=2 \lpcode\F12=\#(code) \rpcode\F12=60
                \hsize=\#(width)pt \hyphenation{\#(cuts)}
                \spaceskip=2pt plus 2pt minus 2pt\parindent=0pt\pretolerance=-1 \tolerance=10000
                \noindent \#(text)\par
                \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent X\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["probe.cls": cl, "main.tex": source],
                                            fontProfile: .computerModern, engineProfile: profile)
                let origin = try XCTUnwrap(doc.pages.first?.runs.last?.xSP)
                XCTAssertEqual(rows(doc).map { $0.map { $0 - origin } }, expected, source)
                let ligatures = try XCTUnwrap(doc.pages.first).runs.filter { $0.texSlot == 12 }
                XCTAssertEqual(ligatures.count, 2)
                XCTAssertEqual(rate == 980 ? ligatures.last?.horizontalPermille : ligatures.first?.horizontalPermille, rate)
            }
        }
    }

    func testZeroKernScriptInURLLeavesTheNucleusAtTheLineEdge() throws {
        // url.sty attaches an invisible script to suppress ligatures.
        // Its script space still advances the following glyph.
        let codes = #"\lpcode\font50=125 \rpcode\font50=220"#
        for script in [#"_{\/}"#, #"^{\/}"#, #"_{\kern0pt}"#, #"^{\kern0pt}"#] {
            try checkInlineMath("A $2\(script)$", width: 35, offsets: [-81920, 2077490], codes: codes)
            try checkInlineMath("$2\(script)2$ A.", width: 35, offsets: [-81920, 278529, 1793500, 2239146], codes: codes)
        }
        try checkInlineMath(#"A $1+2_{\/}$"#, width: 35, offsets: [-81920, 895557, 1395501, 2077490], codes: codes)
        try checkInlineMath(#"A ${22}_{\/}$"#, width: 35, offsets: [-81920, 1749809, 2077490], codes: codes)
    }

    private func checkInlineMath(_ text: String, width: Int, offsets: [Int64],
                                 baselines: [Int64]? = nil, codes: String = "",
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \font\smallroman=cmr7 \font\mathbold=cmbx10
            \begin{document}
            \lpcode\smallroman50=275 \rpcode\smallroman50=325
            \lpcode\mathbold120=150 \rpcode\mathbold120=225
            \lpcode\font49=120 \lpcode\font53=240 \rpcode\font50=220
            \rpcode\font102=500 \rpcode\mathbold102=500 \#(codes)
            \sffamily\lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=\#(width)pt
            \spaceskip=3pt plus14pt minus 1pt \parfillskip=0pt \parindent=0pt
            \noindent \#(text)\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: profile)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last)
            XCTAssertEqual(runs.dropLast().map { $0.xSP - origin.xSP }, offsets, text, file: file, line: line)
            if let baselines {
                XCTAssertEqual(runs.dropLast().map { $0.ySP - origin.ySP }, baselines, text, file: file, line: line)
            }
            XCTAssertTrue(runs.filter { $0.role == "math" }.allSatisfy { $0.horizontalPermille == nil },
                          text, file: file, line: line)
        }
    }

    func testPackedScriptChoiceProtrudesWithTheSelectedTextDigit() throws {
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        func run(_ selected: String, font: String = "cmr7", level: Int = 2, right: Bool = false,
                 profile: BarenEngineProfile = .dvi) throws -> [Int64] {
            let text = right ? #"\parfillskip=0pt \noindent A \hbox{\digit}"# : #"\noindent \hbox{\digit} A."#
            let code = font == "cmr7" ? #"\lpcode\S50=125 \rpcode\S50=200"# : ""
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\S=\#(font) at 7pt \font\Q=\#(font) at 5pt
            \lpcode\font65=125 \rpcode\font46=200 \#(code)
            \hsize=33pt \parindent=0pt \spaceskip=3pt plus 15pt minus 1pt
            \pdfprotrudechars=\#(level)
            \def\digit{$\scriptstyle{\mathchoice{\hbox{2}}{\hbox{2}}{\#(selected)}{\hbox{\Q 2}}}$}
            \#(text)\par
            \pdfprotrudechars=0 \noindent X\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                        fontProfile: .computerModern, engineProfile: profile)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            let chosen = try XCTUnwrap(runs.first { $0.texSlot == 50 })
            XCTAssertEqual(chosen.texFont, font)
            XCTAssertEqual(chosen.sizeSP, 7 * 65536)
            return runs.dropLast().map { $0.xSP - origin }
        }
        let digit = #"\hbox{\S 2}"#
        // DVI offsets from latex. The cmr7 quad is not the cmr10 quad.
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for level in [1, 2] {
                XCTAssertEqual(try run(digit, level: level, profile: profile), [-65309, 392534, 884055])
                XCTAssertEqual(try run(digit, level: level, right: true, profile: profile), [-81920, 2005947])
                XCTAssertEqual(try run(digit, font: "ptmr8t", level: level, profile: profile), [0, 425984, 917505])
            }
        }
        for other in [#"\hbox{\S 2\hskip0pt}"#, #"\hbox{\S\hskip0pt 2}"#, #"\hbox{\S 2\penalty0}"#,
                      #"\hbox{\S 2\kern0pt}"#, #"\hbox{\hbox{\S 2}}"#, #"\raise1pt\hbox{\S 2}"#,
                      #"\hbox{\S A}"#, #"\hbox{\S 22}"#, #"\hbox{\S 2}\kern0pt"#] {
            XCTAssertThrowsError(try run(other), other) {
                XCTAssertTrue(String(describing: $0).contains("ordinary roman paragraph material"), String(describing: $0))
            }
        }
    }

    func testPackedFootnoteMarksUseTheScriptFontAtTheMargin() throws {
        // Positions from latex with pdfTeX protrusion, relative to a plain final line.
        let cases: [(String, [Int64])] = [
            (#"\hbox{$^{1}$} A"#, [-130_617, 1_310_719]),
            (#"A \hbox{$_1$}"#, [-131_072, 1_435_602]),
            (#"\hbox{$^1$} \hbox{$_1$}"#, [-130_617, 1_435_602]),
            (#"\hbox to 10pt{$^1$\hss} B"#, [-130_617, 1_239_721]),
            (#"A \hbox to 10pt{\hss$\m@th^{1}$}"#, [-131_072, 1_435_602]),
            (#"\hbox{\mathsurround=1pt $^1$} B"#, [65_536, 1_239_721]),
            (#"\hbox{\mathsurround=1pt $\m@th^1$} B"#, [-130_617, 1_239_721]),
            (#"\hbox{$\mathsurround=1pt ^1$} B"#, [65_536, 1_239_721]),
            (#"A \hbox{\mathsurround=1pt $^1$}"#, [-131_072, 1_213_325])
        ]
        func positions(_ body: String, _ level: Int, _ profile: BarenEngineProfile) throws -> [Int64] {
            let source = #"""
            \documentclass{probe}\makeatletter\begin{document}
            \lpcode\font65=200 \rpcode\font65=350 \lpcode\font66=100 \rpcode\font66=200
            \font\G=cmr7 at 7pt \lpcode\G49=250 \rpcode\G49=300 \pdfprotrudechars=\#(level)
            \hsize=24pt \spaceskip=3pt plus 30pt minus 10pt \parfillskip=0pt \parindent=0pt
            \noindent \#(body)\par
            \pdfprotrudechars=0 \noindent X\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": t1Probe],
                                        fontProfile: .computerModern, engineProfile: profile)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let origin = try XCTUnwrap(runs.last).xSP
            return runs.dropLast().map { $0.xSP - origin }
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for level in [1, 2] {
                for (body, expected) in cases {
                    XCTAssertEqual(try positions(body, level, profile), expected, body)
                }
            }
            for other in ["x^1", "^1_1", "^{11}", #"^{\hbox{1}}"#, #"^1\kern1pt"#] {
                XCTAssertThrowsError(try positions(#"A \hbox{$\#(other)$}"#, 1, profile), other) {
                    XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\($0)")
                }
                XCTAssertThrowsError(try positions(#"\hbox{$\#(other)$} A"#, 2, profile), other) {
                    XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\($0)")
                }
            }
        }
    }

    func testSingleVerticalMathBoxStopsPackedMarginSearch() throws {
        // DVI offsets in a packed text wrapper. The empty strut also
        // stops the search, whereas a zero-width math shift alone cannot.
        let cases: [(String, [Int64])] = [
            (#"\hbox{$\vcenter{\hbox{C.}}$A} B."#, [0, 473_316, 655_361, 1_831_183, 2_304_682]),
            (#"A \hbox{B.$\vcenter{\hbox{C.}}$}"#, [-81_920, 1_057_675, 1_521_890, 1_703_935, 2_177_251]),
            (#"\hbox{$\vbox{\hbox{C.}}$}A B."#, [0, 473_316, 655_361, 1_831_183, 2_304_682]),
            (#"\hbox{\setbox8=\vbox{\hbox{C.}}$\copy8$}A B."#, [0, 473_316, 655_361, 1_831_183, 2_304_682]),
            (#"A B.\hbox{$\vtop{\hbox{C.}}$}"#, [-81_920, 1_044_750, 1_518_249, 1_703_935, 2_177_251]),
            (#"\hbox{$\vbox to12pt{\vfil}$}A B."#, [0, 1_831_183, 2_304_682]),
            (#"A B.\hbox{$\vbox{}$}"#, [-81_920, 1_700_111, 2_173_610])
        ]
        func measure(_ body: String, _ profile: BarenEngineProfile) throws -> [Int64] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \hsize=36pt \spaceskip=3pt plus 40pt minus 10pt \parfillskip=0pt \parindent=0pt
            \lpcode\font65=125 \rpcode\font46=200 \lpcode\font67=300
            \pdfprotrudechars=2 \pdffontexpand\font 20 20 1 autoexpand\relax\pdfadjustspacing=2
            \noindent \#(body)\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": t1Probe],
                                        fontProfile: .computerModern, engineProfile: profile)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let origin = try XCTUnwrap(runs.last).xSP
            return runs.dropLast().map { $0.xSP - origin }
        }
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (body, expected) in cases { XCTAssertEqual(try measure(body, profile), expected, body) }
            for other in [#"\hbox{C.}"#, #"x"#, #"x\vbox{}"#, #"\vbox{}^2"#,
                          #"\vbox{}\vbox{}"#, #"\raise1pt\vbox{}"#] {
                XCTAssertThrowsError(try measure(#"\hbox{$\#(other)$}A B."#, profile), other) {
                    XCTAssertTrue(String(describing: $0).contains("ordinary roman"), "\($0)")
                }
            }
        }
    }

    func testPageMarksMigrateFromExpandedLinesWithoutSuppressingProtrusion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // latex DVI, relative to the X of the following paragraph.
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let cases = [
                (#"\mark{X}A B."#, "PFX:,X,X,,,", 1),
                (#"\marks1{F}A\marks1{G} B.\marks1{H} A\marks1{J} B.\marks1{K}"#, "PFX:,,,,F,K", 2)
            ]
            for (body, expected, count) in cases {
                let source = #"""
                \documentclass{article}\pagestyle{empty}\begin{document}
                \hsize=22pt \parfillskip=0pt \spaceskip=3pt plus 10pt minus 2pt \parindent=0pt
                \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
                \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2
                \noindent \#(body)\par\noindent X Z.\par\newpage
                \typeout{PFX:\topmark,\firstmark,\botmark,\topmarks1,\firstmarks1,\botmarks1}\noindent Z.
                \end{document}
                """#
                try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
                let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                    texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: engine).document
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [expected])
                XCTAssertEqual(doc.pages.count, 2)
                let runs = try XCTUnwrap(doc.pages.first).runs
                let anchor = try XCTUnwrap(runs.suffix(3).first)
                let line: [Int64] = [-81_920, 913_679, 1_387_178]
                XCTAssertEqual(runs.dropLast(3).map { $0.xSP - anchor.xSP }, count == 2 ? line + line : line)
            }
        }
    }

    func testMarksOnWrappedLinesMoveWithTheirPageButNotOutOfNestedBoxes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func compile(_ body: String) throws -> PageDocument {
            let source = #"""
            \documentclass{article}\textheight=22pt\pagestyle{empty}\begin{document}
            \hsize=22pt \parfillskip=0pt \spaceskip=3pt plus 10pt minus 2pt \parindent=0pt
            \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2\relax
            \clubpenalty=0\widowpenalty=0
            \noindent \#(body)\par\newpage
            \typeout{PFX:\topmarks1,\firstmarks1,\botmarks1}\noindent Z.\par\newpage
            \typeout{PFX:\topmarks1,\firstmarks1,\botmarks1}\noindent Q.
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi).document
        }
        let doc = try compile(#"""
        A\marks1{A} B.\marks1{B} A\marks1{C} B.\marks1{D}
        A\marks1{E} B.\marks1{F} A\marks1{G} B.\marks1{H}
        A\marks1{I} B.\marks1{J} A\marks1{K} B.\marks1{L}
        """#)
        XCTAssertEqual(doc.pages.count, 5)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:H,I,L", "PFX:L,L,L"])
        XCTAssertThrowsError(try compile(#"\hbox{\marks1{Y}}A B."#)) {
            XCTAssertTrue(String(describing: $0).contains("A mark inside this boxed paragraph is unsupported"), "\($0)")
        }
    }

    func testCenteredTableKeepsItsScaleAndDoesNotHideSiblingText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func compile(_ body: String, _ profile: BarenEngineProfile) throws -> PageDocument {
            let source = #"""
            \documentclass{article}\usepackage{graphicx}\pagestyle{empty}
            \begin{document}\hsize=140pt\parindent=0pt
            \lpcode\font65=125\rpcode\font66=200\pdfprotrudechars=2
            \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2\relax
            \noindent Top\par
            {\centering\noindent \#(body)\par}
            \noindent End\par\end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            return try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile).document
        }
        // latex, relative to the T of Top. Apply the original DVI
        // scale special about its recorded origin before rounding to sp.
        let table = #"\begin{tabular}{rlr}A & Q & g\\ \hline 10 & 27 & B \\ 11 & 91 & Z\end{tabular}"#
        let box = #"\vbox{\hbox{ABC}\hbox{DEF}}"#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let cases: [(String, [Int64])] = [
                (#"\resizebox{60pt}{!}{\#(table)}"#, [623339, 3151238, 716571, 5798704, 2237518, 2982570]),
                (#"\scalebox{0.8}{\#(box)}"#, [524288, 4015898, 551232, 4773204, 1180378, 1966810]),
                (#"\hbox{\kern2pt\hbox{\#(box)}\kern1pt}"#, [655360, 3905762, 640795, 4852395, 1427227, 2213659])
            ]
            for (body, expected) in cases {
                let runs = try compile(body, engine).pages.flatMap(\.runs)
                let top = try XCTUnwrap(runs.first)
                let middle = runs.dropFirst(3).dropLast(3)
                let first = try XCTUnwrap(middle.first), last = try XCTUnwrap(middle.last)
                let end = try XCTUnwrap(runs.suffix(3).first)
                XCTAssertEqual([first.sizeSP, first.xSP - top.xSP, first.ySP - top.ySP,
                                last.xSP - top.xSP, last.ySP - top.ySP, end.ySP - top.ySP], expected)
                XCTAssertTrue(middle.allSatisfy { $0.horizontalPermille == nil })
            }
            // Centering via leftskip/rightskip permits text siblings.
            // Neither inspection nor painting may lose the adjacent glyph.
            let siblings: [(String, String, [Int64])] = [
                (#"A\hbox{\#(box)}"#, "AABCDEF", [3586274, 4077795, 4569316, 5033531, 4077795, 4578418, 5024428]),
                (#"\hbox{\#(box)}B"#, "ABCDEFB", [3706423, 4197944, 4662159, 3706423, 4207046, 4653056, 5135475])
            ]
            for (body, letters, positions) in siblings {
                let runs = try compile(#"\hbox{\#(body)}"#, engine).pages.flatMap(\.runs)
                let top = try XCTUnwrap(runs.first)
                let middle = runs.dropFirst(3).dropLast(3)
                XCTAssertEqual(middle.map(\.text).joined(), letters)
                XCTAssertEqual(middle.map { $0.xSP - top.xSP }, positions)
            }
        }
    }

    func testNegativeHangingLabelIsRigidWhileTheFollowingTextShrinks() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}\hsize=23pt \parindent=0pt\spaceskip=3pt plus 2pt minus 1pt
        \lpcode\font65=125\rpcode\font46=200\pdfprotrudechars=2
        \pdffontexpand\font 20 20 1 autoexpand\pdfadjustspacing=2\relax
        \noindent \hbox to -4pt{\hss[1]\hss}\hskip0pt A A A A.\par\noindent X\par
        \end{document}
        """#
        let cls = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": cls],
                                        fontProfile: .computerModern, engineProfile: engine)
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last)
            // latex DVI, measured from the X following the paragraph.
            XCTAssertEqual(runs.dropLast().map { $0.xSP - origin.xSP },
                           [-476958, -294913, 32768, -262144, 381746, 1025637, -81920, 409601])
            XCTAssertTrue(runs.prefix(3).allSatisfy { $0.horizontalPermille == nil })
            XCTAssertEqual(runs.dropFirst(3).prefix(3).compactMap(\.horizontalPermille), [980, 980, 980])
        }
    }

    func testFloatWithAMathWrappedVerticalAlignmentKeepsItsOwnSpacing() throws {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize
        \paperwidth=8.5in\paperheight=11in\textwidth=345pt\textheight=550pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt
        \onecolumn\raggedbottom\pagestyle{empty}
        \newcounter{table}\def\ftype@table{2}\def\fps@table{tbp}\def\ext@table{lot}
        \newenvironment{table}{\@float{table}}{\end@float}
        """#
        func render(_ paragraph: String, adjustment: Int, profile: BarenEngineProfile) throws -> Data {
            let input = #"""
            \documentclass{probe}\pagestyle{empty}\begin{document}
            \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
            \lpcode\F65=150 \rpcode\F66=225
            \pdfadjustspacing=\#(adjustment) \pdfprotrudechars=\#(adjustment)
            \setbox8=\vbox{\halign{#&#\cr A&B\cr}}
            \begin{table}[ht]\centering
            \noindent\#(paragraph)\par
            \end{table}
            \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent X\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": cls],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABX")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return try encoder.encode(doc.pages)
        }
        let table = #"\vcenter{\halign{#&#\cr A&B\cr}}"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for body in [table, #"\vbox{\halign{#&#\cr A&B\cr}}"#, #"\vtop{\halign{#&#\cr A&B\cr}}"#,
                         #"\box8"#, #"\copy8"#] {
                let wrapped = #"\hbox{$\#(body)$}"#
                let expected = try render(wrapped, adjustment: 0, profile: profile)
                XCTAssertEqual(try render(wrapped, adjustment: 2, profile: profile), expected, body)
            }
            let left = #"$\vcenter{\hbox{A}}$"#
            let right = #"$\vcenter{\hbox{B}}$"#
            for gap in [#" \vspace{10pt} "#, #"\hfill"#, #" \vspace{-4pt} \vspace{3pt} "#] {
                for tail in [#" \vspace{-5pt}"#, #" \hfill"#, #" \hfil"#, #" \hskip2pt\hfill"#] {
                    let pair = left + gap + right + tail
                    let expected = try render(pair, adjustment: 0, profile: profile)
                    XCTAssertEqual(try render(pair, adjustment: 2, profile: profile), expected, pair)
                }
            }
            for box in [#"\box8"#, #"\copy8"#, #"\vtop{\hbox{AB}}"#, #"\vbox{\hbox{AB}}"#] {
                let surrounded = #"\mathsurround=2pt $\#(box)$"#
                let expected = try render(surrounded, adjustment: 0, profile: profile)
                XCTAssertEqual(try render(surrounded, adjustment: 2, profile: profile), expected, box)
            }
            XCTAssertThrowsError(try render(left + #" \hfill "# + right + #" \special{x}\hfill"#,
                                            adjustment: 2, profile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("special"), "\(error)")
            }
            for mixed in [#"\hbox{$x\#(table)$}"#, #"\hbox{$\#(table)x$}"#, #"\hbox{$\#(table)^2$}"#,
                          left + #" \vspace{3pt} X "# + right,
                          left + #" \hfill "# + right + #" X \hfill"#,
                          left + #" \hfill "# + right + #"\penalty0 \hfill"#] {
                XCTAssertThrowsError(try render(mixed, adjustment: 2, profile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Font expansion"), "\(error)")
                }
            }
        }
    }

    func testCenteredVerticalBoxesKeepTheirInnerLineMargins() throws {
        // Fixed coordinates relative to the left margin in pdfTeX DVI.
        // The outer fil/fill glue must still move the box as a unit.
        let cases: [(String, [Int64])] = [
            (#"\noindent\hfil\box8"#, [1_218_970, 1_907_099]),
            (#"\noindent\hfil\box9\hfil\hbox{}"#, [803_909, 1_492_038]),
            (#"\indent\hfil\box8"#, [1_218_970, 1_907_099]),
            (#"\noindent\hfil\copy8\hfill\box9\hfil\hbox{}"#, [-26_214, 661_915, 2_464_154, 3_152_283])
        ]
        let cls = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (body, expected) in cases {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
            \pdfadjustspacing=2 \pdfprotrudechars=2 \lpcode\F65=40\rpcode\F65=60
            \hsize=62pt \parindent=0pt \spaceskip=3pt plus 4000sp minus 4000sp
            \tolerance=10000 \pretolerance=100 \parfillskip=0pt plus 1fil\relax
            \setbox8=\vbox{\hsize=24pt\noindent A A\par}
            \setbox9=\vtop{\hsize=24pt\noindent A A\par}
            \#(body)\par
            \pdfadjustspacing=0 \pdfprotrudechars=0 \noindent A\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cls],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let lines = rows(doc)
            let origin = try XCTUnwrap(lines.last?.first)
            XCTAssertEqual(lines.dropLast().map { $0.map { $0 - origin } }, [expected], body)
        }
    }

    func testLevelOneDoesNotChangeTheLineBreakSelection() throws {
        let doc = try compile("03-breaks")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MT:") }, ["MT:lines-0=3", "MT:lines-1=3"])
        XCTAssertEqual(rows(doc), [
            [8799519], [8799519, 9291040], [8799519, 9200017],
            [8733983], [8733983, 9225504], [8799519, 9200017]
        ])
    }

    func testScoringUsesTheNonfinalRightEdgeAtLevelTwoAndAbove() throws {
        let doc = try compile("10-scoring")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=3", "R134:lines-0=3", "R134:lines-1=3",
                        "R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(doc).suffix(4)), Array(repeating: [
            [8799519, 9487648, 9979169], [8799519, 9200017]
        ], count: 2).flatMap { $0 })
    }

    func testOnlyCanonicalZeroFinalFillExposesTheScoringRightEdge() throws {
        let enabled = try compile("11-zero-fill")
        let masked = try compile("12-masked-fill")
        let original = ["R134:lines--1=2", "R134:lines-0=2", "R134:lines-1=2"]
        XCTAssertEqual(enabled.messages.filter { $0.hasPrefix("R134:") },
                       original + ["R134:lines-2=1", "R134:lines-3=1"])
        XCTAssertEqual(masked.messages.filter { $0.hasPrefix("R134:") },
                       original + ["R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(enabled).suffix(2)), Array(repeating: [8799519, 9487648, 9979169], count: 2))
        XCTAssertEqual(Array(rows(masked).suffix(4)), [[8799519], [8799519, 9291040], [8799519], [8799519, 9291040]])
    }

    func testNegativeRightMarginStillOverflowsAfterAWinnerWithMaskedScore() throws {
        let doc = try compile("13-signed-masked")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=1", "R134:lines-0=1", "R134:lines-1=1",
                        "R134:lines-2=1", "R134:lines-3=1"])
        XCTAssertEqual(rows(doc), Array(repeating: [8799519, 9487648, 9979169], count: 5))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Overfull line") },
                       Array(repeating: "Overfull line on page 1, 116511 sp", count: 3))
    }

    func testNegativeRightMarginCanSplitTheFinalLineWhenTheFillIsZero() throws {
        let doc = try compile("14-signed-zero")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:lines--1=1", "R134:lines-0=1", "R134:lines-1=1",
                        "R134:lines-2=2", "R134:lines-3=2"])
        XCTAssertEqual(Array(rows(doc).suffix(4)), [[8799519], [8799519, 9291040], [8799519], [8799519, 9291040]])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Overfull line") },
                       ["Overfull line on page 1, 116511 sp"])
    }

    func testPackSamplesCodeAndLevelAfterGlyphEntry() throws {
        XCTAssertEqual(rows(try compile("04-scoped")), [
            [8865055, 9857195, 10321410],
            [8799519, 9726123, 10190338],
            [8865055, 9857195, 10321410]
        ])
    }

    func testPackingCanBecomeOverfullWithoutChangingTheBreak() throws {
        let doc = try compile("05-overfull")
        XCTAssertEqual(rows(doc), [[8930591, 9618720, 10082935]])
        XCTAssertTrue(doc.messages.contains("MT:packed=1/1000000"))
        XCTAssertTrue(doc.messages.contains("Overfull line on page 1, 220277 sp"))
    }

    func testPDFTeXReaderScoresLogicalEdgesAndRoundsEachAbsoluteOriginOnce() throws {
        // Physical positions in latex's DVI relative to the neutral X, in
        // cmr10 units. Only level two fits the first three glyphs on a line.
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (level, offsets): (Int, [[Int64]]) in [
            (1, [[-131072], [-131072, 360449], [0, 400498], [0]]),
            (2, [[-131072, 557057, 1048578], [0, 400498], [0]])
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \pdfprotrudechars=\#(level)
            \begin{document}\lpcode\font65=200
            \hsize=19pt \rightskip=0pt plus100pt \spaceskip=3pt \parindent=0pt
            \noindent\penalty10000 A A. ZZ\par
            \pdfprotrudechars=0 \noindent X\par\end{document}
            """#
            for scale in [80, 100, 137, 200] {
                let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                    marginsMM: .init(top: 9.15, right: 8.4, bottom: 9.75, left: 10.35), textScalePercent: scale)
                let doc = try Baren.compile(entry: "main.tex", files: ["probe.cls": cl, "main.tex": source],
                                            fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: reader)
                let left = Int64((10.35 * (72.27 / 25.4) * 65_536 * 100 / Double(scale)).rounded())
                let expected = offsets.map { row in row.map { ((left + $0) * Int64(scale) + 50) / 100 } }
                XCTAssertEqual(rows(doc), expected, "level \(level) at \(scale)%")
                let runs = try XCTUnwrap(doc.pages.first?.runs)
                XCTAssertEqual(runs.map(\.text).joined(), "AA.ZZX")
                XCTAssertTrue(runs.allSatisfy { $0.texFont == "cmr10" })
                XCTAssertNil(doc.readerPaperWarnings)
            }
        }
    }

    func testPDFTeXReaderKeepsSignedEdgesAndReportsOffSheetGlyphs() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 9, right: 8, bottom: 10, left: 0), textScalePercent: 137)
        let doc = try Baren.compileProject(entry: "02-edges.tex", root: fixtures, maxPasses: 1,
            texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern,
            engineProfile: .pdfTeX, readerLayout: reader).document
        // Same reference as testPackingRecomputesSpacingAndRoundsSignedQuads.
        let expected = signedEdgeRows.map { row in row.map { Int64((Double($0 - 8799519) * 137 / 100).rounded()) } }
        XCTAssertEqual(rows(doc), expected)
        let warnings = try XCTUnwrap(doc.readerPaperWarnings)
        XCTAssertEqual(warnings.map(\.edge), [.left])
        XCTAssertEqual(warnings.map(\.count), [2])
    }

    func testOtherReaderAndNonPdfTeXProfilesRejectTheActiveSubset() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10), textScalePercent: 100)
        let source = #"""
        \documentclass{probe}
        \begin{document}
        \pdfprotrudechars=1 \noindent AB\par
        \end{document}
        """#
        let files = ["test.tex": source,
                     "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#]
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: files, fontProfile: .computerModern,
                                              engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: files, fontProfile: .computerModern,
                                              engineProfile: .standard, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        let preamble = source.replacingOccurrences(
            of: #"\begin{document}"# + "\n" + #"\pdfprotrudechars=1 "#,
            with: #"\pdfprotrudechars=1 \lpcode\font65=100"# + "\n" + #"\begin{document}"# + "\n")
        XCTAssertTrue(preamble.components(separatedBy: "\n")[1].hasPrefix(#"\pdfprotrudechars"#))
        var preambleFiles = files
        preambleFiles["test.tex"] = preamble
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: preambleFiles, fontProfile: .computerModern,
                                               engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("test.tex:2:"), "\($0)")
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        var scoringFiles = files
        scoringFiles["test.tex"] = source.replacingOccurrences(of: "pdfprotrudechars=1", with: "pdfprotrudechars=2")
        XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: scoringFiles, fontProfile: .computerModern,
                                              engineProfile: .dvi, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("with Reader layout"), "\($0)")
        }
        for (profile, fonts) in [(BarenEngineProfile.pTeX, BarenFontProfile.computerModern),
                                 (.upTeX, .computerModern), (.standard, .bundled)] {
            for sample in [files, scoringFiles] {
                XCTAssertThrowsError(try Baren.compile(entry: "test.tex", files: sample, fontProfile: fonts,
                                                      engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("pdfprotrudechars"), "\($0)")
                }
            }
        }
    }

    func testScoringPreservesNeutralLevelsAndSamplesEffectiveCodesAfterGlyphEntry() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \hsize=19pt \parindent=0pt \spaceskip=3pt \rightskip=0pt plus 100pt \parfillskip=0pt
        \pdfprotrudechars=3 \noindent A A.\par\edef\lines{\the\prevgraf}\typeout{R134:neutral=\lines}
        \pdfprotrudechars=1 \noindent A A.\rpcode\font46=200 \pdfprotrudechars=2 \par
        \edef\lines{\the\prevgraf}\typeout{R134:live=\lines}
        {\advance\pdfprotrudechars1\relax \noindent A A.\par
         \edef\lines{\the\prevgraf}\typeout{R134:scoped=\the\pdfprotrudechars/\lines}}
        \rpcode\font46=0 \noindent A A.\par\edef\lines{\the\prevgraf}\typeout{R134:clear=\the\pdfprotrudechars/\lines}
        \end{document}
        """#
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        let doc = try Baren.compile(entry: "test.tex", files: ["test.tex": source, "probe.cls": cl],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R134:") },
                       ["R134:neutral=2", "R134:live=1", "R134:scoped=3/1", "R134:clear=2/2"])
    }

    func testCumulativeGlueRoundingDoesNotInventAnOverfullLine() throws {
        let doc = try compile("06-cumulative")
        XCTAssertEqual(rows(doc), [[8799519, 9537860, 10248895, 10987236, 11451451],
                                   [8799519, 9537873, 10248920, 10987274, 11451489]])
        XCTAssertFalse(doc.messages.contains(where: { $0.contains("Overfull") }))
    }

    func testZeroCodesRetainDefaultBreaksAndPacking() throws {
        let doc = try compile("07-zero-codes")
        let actual = rows(doc)
        XCTAssertEqual(actual.count, 6)
        XCTAssertEqual(Array(actual.prefix(2)), Array(actual.dropFirst(2).prefix(2)))
        XCTAssertEqual(Array(actual.prefix(2)), Array(actual.suffix(2)))
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("R133:") },
                       ["R133:lines0=2", "R133:lines1=2", "R133:cleared=2"])
    }

    func testSignedHalfTiesAreAsymmetricAndLiveQuadRemainsExplicitlyUnsupported() throws {
        XCTAssertEqual(rows(try compile("08-half-rounding")), [[8471838], [9127199]])
        XCTAssertThrowsError(try compile("09-live-quad-boundary")) {
            XCTAssertTrue(String(describing: $0).contains("Only interword space font parameters can be assigned"), "\($0)")
        }
    }

    func testLocalMathT1TypewriterUsesTheSelectedQuadForProtrusion() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Relative to I on the following line, from latex DVI.
        let cases: [(String, String, [Int64])] = [
            ("9", #"$\fam0\textfont0\font A\mathchar64B$ Z"#, [-105258, 204324, 513906, 3753650]),
            ("10", #"X $\fam0\textfont0\font A\mathchar64B$"#, [0, 3182643, 3526623, 3870603]),
            ("10.95", #"$\fam0\textfont0\font A_1\mathchar64B$ Z"#, [-126081, 244746, 556046, 926873, 3692405])
        ]
        for (size, body, expected) in cases {
            let source = #"""
            \documentclass{article}\usepackage[T1]{fontenc}\pagestyle{empty}
            \begin{document}\fontsize{\#(size)}{18}\selectfont\ttfamily
            \hsize=62pt\parindent=0pt\parfillskip=0pt\spaceskip=3pt plus52pt minus2pt
            \lpcode\font65=170\rpcode\font66=220 \pdfprotrudechars=2
            \noindent \#(body)\par
            \pdfprotrudechars=0 \noindent I\par
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi).document
            let runs = doc.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last)
            XCTAssertEqual(runs.dropLast().map { $0.xSP - origin.xSP }, expected)
        }
    }

    func testTimesCorkProtrusionStateIsAFullByteTableOnThePhysicalSize() throws {
        let doc = try compile("15-t1-state")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("T1:") }, [
            "T1:face=ptmr8t/655360/473168/290976", "T1:initial/0/0/0",
            "T1:group/1000/-1000/11/79/7", "T1:isolated/0/0/0",
            "T1:independent/-333/-399/1000/0", "T1:null/333"
        ])
    }

    func testTimesCorkPhysicalSlotsAndScaleDrivePacking() throws {
        let doc = try compile("16-t1-glyphs")
        XCTAssertEqual(rows(doc), [
            [8799519, 9090495, 9760271, 10233439],
            [8668447, 8959423, 9629199, 10102367],
            [8668447, 8959423, 9629199, 10102367],
            [8668447, 8668447, 9338223],
            [8697479, 9123330, 9385208, 9811059]
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.texFont), Array(repeating: "ptmr8t", count: 19))
        XCTAssertEqual(runs.map(\.texSlot), [
            233, 65, 65, 233, 233, 65, 65, 233, 233, 65, 65, 255, 23, 65, 23, 65, 233, 65, 46
        ])
        XCTAssertEqual(Array(runs.map(\.advanceSP).suffix(7)), [0, 473168, 0, 425851, 261878, 425851, 147456])
    }

    func testTimesLigatureAndQuotationScoringUseShapedSlots() throws {
        let doc = try compile("17-t1-scoring")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("T1:") }, [
            "T1:ascii/0/3", "T1:ascii/1/3", "T1:ascii/2/2", "T1:ascii/3/2",
            "T1:ffi/0/3", "T1:ffi/1/3", "T1:ffi/2/2",
            "T1:quote/0/3", "T1:quote/1/3", "T1:quote/2/2"
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texSlot == 30 }.map(\.advanceSP), Array(repeating: 566224, count: 6))
        XCTAssertEqual(runs.filter { $0.texSlot == 16 || $0.texSlot == 17 }.map(\.advanceSP),
                       Array(repeating: 290976, count: 6))
        XCTAssertEqual(runs.filter { $0.texSlot == 30 }.first?.xSP, 8799519)
        XCTAssertTrue(runs.contains { $0.texSlot == 30 && $0.xSP == 8668447 })
        XCTAssertTrue(runs.contains { $0.texSlot == 16 && $0.xSP == 8668447 })
    }

    func testTimesFinalFillMasksScoreNotPackingAndSignedAmountCanOverflow() throws {
        let doc = try compile("18-t1-fill")
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("T1:") }, [
            "T1:zero/0/2", "T1:zero/1/2", "T1:zero/2/1", "T1:fil/0/2", "T1:fil/1/2", "T1:fil/2/2",
            "T1:signed/0/1", "T1:signed/1/1", "T1:signed/2/2"
        ])
        XCTAssertEqual(rows(doc).suffix(4), [[8799519, 9469295, 9942463], [9017753, 9687529, 10160697],
                                            [9017753], [9017753, 9490921]])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("Overfull line") },
                       ["Overfull line on page 1, 443018 sp"])
    }

    func testTimesRightPackingUsesVirtualSlotsRatherThanVFPaintCharacters() throws {
        let runs = try compile("19-t1-right-packing").pages.flatMap(\.runs)
        for (slot, x) in [(UInt8(255), Int64(9880863)), (30, 9904463), (17, 9852031)] {
            XCTAssertEqual(runs.filter { $0.texSlot == slot }.map(\.xSP), [x, x, x + 114688])
        }
    }

    func testTimesRightPackingUsesSlot223RatherThanEitherPaintedS() throws {
        let runs = try compile("20-t1-double-paint").pages.flatMap(\.runs)
        let glyphs = runs.filter { $0.texSlot == 223 }
        XCTAssertEqual(glyphs.map(\.xSP), [9872999, 9872999, 9987687])
        XCTAssertEqual(glyphs.map(\.advanceSP), [728760, 728760, 728760])
    }

    func testTimesProtrusionRejectsAnObservableMetricShadow() throws {
        let source = #"""
        \documentclass{probe}
        \begin{document}
        \font\Times=ptmr8t \Times
        \lpcode\font73=175 \pdfprotrudechars=1 \noindent I\par
        \end{document}
        """#
        let cl = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        let sourceFiles = ["test.tex": source, "probe.cls": cl]
        let metricPath = "fonts/tfm/adobe/times/ptmr8t.tfm"
        let stock = Data(PackageResources.ptmr8t_tfm)
        let other = Data(PackageResources.ptmb8t_tfm)
        let stockLocal = try Baren.compileProject(entry: "test.tex", files: sourceFiles, byteFiles: ["ptmr8t.tfm": stock],
                                                 maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(rows(stockLocal.document), [[4621598]])
        XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", files: sourceFiles, byteFiles: ["ptmr8t.tfm": other],
                                                      maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting ptmr8t.tfm for stock Times margin protrusion: ptmr8t.tfm"), "\($0)")
        }
        XCTAssertEqual(rows(try Baren.compileProject(entry: "test.tex", files: sourceFiles, byteFiles: [metricPath: other],
                                                      maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi).document),
                       [[4621598]])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appendingPathComponent("project")
        let dist = root.appendingPathComponent("profile")
        let reference = dist.appendingPathComponent(metricPath)
        for dir in [repo, dist.appendingPathComponent("tex"), reference.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        for (name, text) in sourceFiles {
            try text.write(to: repo.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let opts = try ProjectInputs.sources(root: repo, texmf: dist, engineProfile: .dvi)
        let nested = repo.appendingPathComponent(metricPath)
        try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
        try stock.write(to: nested)
        try other.write(to: reference)
        XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", project: opts, maxPasses: 1,
                                                       captureInputs: true, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting ptmr8t.tfm for stock Times margin protrusion: texmf-dist/" + metricPath), "\($0)")
        }
        let (stop, originalError) = try StoppedProject.capture(entry: "test.tex", root: repo, texmf: dist,
                                                                     maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(stop.project.stockTimesMetric, other)
        XCTAssertNil(stop.project.byteFiles?[metricPath], "Only the independently selected metric was read.")
        XCTAssertEqual(try stop.replay(), originalError)
        try other.write(to: nested)
        try stock.write(to: reference)
        let observed = try Baren.compileProject(entry: "test.tex", project: opts, maxPasses: 1,
                                                 captureInputs: true, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(rows(observed.output.document), [[4621598]])
        XCTAssertEqual(observed.portable?.stockTimesMetric, stock)
        XCTAssertNil(observed.portable?.byteFiles?[metricPath])
        XCTAssertNil(observed.portable?.origins[metricPath])
        XCTAssertFalse(observed.portable?.distributionFiles?.contains(metricPath) ?? false)

        // Ordinary lookup sees the nested project file, never the independently
        // captured distribution metric at the same name.
        let marked = source.replacingOccurrences(of: #"\lpcode"#, with:
            #"\IfFileExists{fonts/tfm/adobe/times/ptmr8t.tfm}{\typeout{ordinary YES}}{\typeout{ordinary NO}} \lpcode"#)
        let entry = repo.appendingPathComponent("test.tex")
        try marked.write(to: entry, atomically: true, encoding: .utf8)
        func capture() throws -> Baren.MeasuredOutput {
            try Baren.compileProject(entry: "test.tex", project: opts, maxPasses: 1,
                                     captureInputs: true, fontProfile: .computerModern, engineProfile: .dvi)
        }
        func replay(_ project: PortableProject) throws -> CompilationOutput {
            let wire = try JSONDecoder().decode(PortableProject.self, from: JSONEncoder().encode(project))
            return try Baren.compileProject(entry: wire.entry, files: wire.files, byteFiles: wire.byteFiles ?? [:],
                                            origins: wire.origins, distributionFiles: wire.distributionFiles ?? [],
                                            stockTimesMetric: wire.stockTimesMetric,
                                            maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)
        }
        let visible = try capture()
        XCTAssertEqual(visible.output.document.messages, ["ordinary YES"])
        let portable = try XCTUnwrap(visible.portable)
        XCTAssertEqual(portable.byteFiles?[metricPath], other)
        XCTAssertEqual(portable.stockTimesMetric, stock)
        let replayed = try replay(portable)
        XCTAssertEqual(replayed.document.messages, ["ordinary YES"])
        XCTAssertEqual(rows(replayed.document), [[4621598]])
        try FileManager.default.removeItem(at: nested)
        let invisible = try capture()
        XCTAssertEqual(invisible.output.document.messages, ["ordinary NO"])
        XCTAssertEqual(try replay(XCTUnwrap(invisible.portable)).document.messages, ["ordinary NO"])
        XCTAssertEqual(rows(invisible.output.document), [[4621598]])

        var cache = BarenCompilationCache()
        let compileCached = { (cache: inout BarenCompilationCache) in
            try cache.compileProject(entry: "test.tex", root: repo, maxPasses: 1, texmf: dist,
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        _ = try compileCached(&cache)
        _ = try compileCached(&cache)
        XCTAssertTrue(cache.reusedLastCompilation)
        try other.write(to: reference)
        XCTAssertThrowsError(try compileCached(&cache)) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting ptmr8t.tfm"), "\($0)")
        }
    }

    private let t1Probe = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#

    func testAdditionalT1EdgesUseTheActualQuadAtEachDesignSize() throws {
        // First A in latex's DVI relative to a neutral A (8799519 sp).
        let cases: [(String, String, Int, Int64)] = [
            ("ectt0800", "8", 125, 8729904), ("ectt1000", "10", 125, 8713524),
            ("ectt1095", "10.95", 125, 8706812), ("ectt3583", "35.83", 125, 8513767),
            ("pcrr8t", "10", 125, 8717599),
            ("ptmri8t", "10", 125, 8717599), ("ptmbi8t", "10", 125, 8717599),
            ("pplri8t", "10", 125, 8717599), ("pplbi8t", "10", 125, 8717599),
            ("ptmbc8t", "10", 125, 8717599), ("pplbc8t", "10", 125, 8717599),
            ("ptmb8t", "10", 125, 8717599), ("pplb8t", "10", 125, 8717599),
            ("ptmrc8t", "10", 175, 8684831), ("pplr8t", "10", 175, 8684831),
            ("ecrm0500", "5", -100, 8844109), ("ecrm1095", "10.95", 225, 8638971),
            ("ecrm3583", "35.83", 225, 8326706), ("ecrm1000", "12", 175, 8661927),
            ("pplrc8t", "17.28", 175, 8601338), ("ecsl0500", "5", -100, 8844109),
            ("ecsl1095", "10.95", 225, 8638971), ("ecsl3583", "35.83", 225, 8326706),
            ("ecbx0500", "5", -100, 8849205), ("ecbx1095", "10.95", 225, 8615056),
            ("ecbx3583", "35.83", 225, 8257982), ("ecti0500", "5", -100, 8846146),
            ("ecbi0500", "5", -100, 8847343),
            ("ecti1095", "10.95", 225, 8635768), ("ecti3583", "35.83", 225, 8316836),
            ("ecbi1095", "10.95", 225, 8610427), ("ecbi3583", "35.83", -100, 9046762)
        ]
        for (name, size, code, x) in cases {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=\#(name) at \#(size)pt \test
            \lpcode\font65=\#(code) \rpcode\font46=275
            \pdfprotrudechars=0 \noindent A.\par
            \pdfprotrudechars=1 \noindent A.\par
            \pdfprotrudechars=2 \noindent A.\par
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compileProject(entry: "test.tex", files: ["test.tex": source, "probe.cls": t1Probe],
                    maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
                let positions = rows(doc).compactMap(\.first)
                let origin = try XCTUnwrap(positions.first)
                XCTAssertEqual(positions.map { $0 - origin }, [0, x - 8799519, x - 8799519], name)
            }
        }
    }

    func testECMetricsStayDistinctEvenWhenTheirQuadsMatchRoman() throws {
        let sizes = "0500 0600 0700 0800 0900 1000 1095 1200 1440 1728 2074 2488 2986 3583".split(separator: " ")
        for size in sizes {
            var metrics = Set<Data>()
            for name in ["ecrm", "ecsl", "ecbx", "ecti", "ecbi"] {
                let face = try XCTUnwrap(StockT1Metric.faces[name + size])
                XCTAssertEqual(face.path, "fonts/tfm/jknappen/ec/\(name)\(size).tfm")
                XCTAssertTrue(metrics.insert(Data(face.bytes)).inserted, name + size)
            }
        }
        XCTAssertEqual(StockT1Metric.faces["pplrc8t"]?.path, "fonts/tfm/adobe/palatino/pplrc8t.tfm")
    }

    func testTypewriterEdgeMetricsDoNotAuthorizeExpansion() throws {
        for size in "0800 0900 1000 1095 1200 1440 1728 2074 2488 2986 3583".split(separator: " ") {
            let name = "ectt" + String(size)
            XCTAssertEqual(StockT1Metric.faces[name]?.path, "fonts/tfm/jknappen/ec/" + name + ".tfm")
            XCTAssertFalse(StockT1Metric.supportsExpansion(name))
        }
        XCTAssertNil(StockT1Metric.faces["ectt0500"])
        XCTAssertEqual(StockT1Metric.faces["pcrr8t"]?.path, "fonts/tfm/adobe/courier/pcrr8t.tfm")
        XCTAssertFalse(StockT1Metric.supportsExpansion("pcrr8t"))
    }

    func testT1EdgesRejectOtherShapesAtTheSameSize() throws {
        for (name, wrong) in [
            ("pcrr8t", PackageResources.ptmr8t_tfm), ("ectt1000", PackageResources.ecrm1000_tfm),
            ("ptmri8t", PackageResources.ptmr8t_tfm), ("ptmbi8t", PackageResources.ptmri8t_tfm),
            ("pplri8t", PackageResources.pplr8t_tfm), ("pplbi8t", PackageResources.pplri8t_tfm),
            ("ptmbc8t", PackageResources.ptmrc8t_tfm), ("pplbc8t", PackageResources.pplrc8t_tfm),
            ("ptmb8t", PackageResources.ptmr8t_tfm), ("pplb8t", PackageResources.pplr8t_tfm),
            ("pplrc8t", PackageResources.pplr8t_tfm), ("ecsl1000", PackageResources.ecrm1000_tfm),
            ("ecbx1000", PackageResources.ecrm1000_tfm), ("ecti1000", PackageResources.ecsl1000_tfm),
            ("ecbi1000", PackageResources.ecti1000_tfm), ("ecbi1000", PackageResources.ecbx1000_tfm)
        ] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\test=\#(name) \lpcode\test65=125
            \noindent A\par\end{document}
            """#
            let files = ["test.tex": source, "probe.cls": t1Probe]
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", files: files, byteFiles: [:],
                                                               stockT1Metrics: [name: Data(wrong)],
                                                               maxPasses: 1, fontProfile: .computerModern, engineProfile: profile)) {
                    XCTAssertTrue(String(describing: $0).contains("Conflicting \(name).tfm"), "\($0)")
                }
            }
        }
    }

    func testVerticalBoxesShareTheDocumentT1MarginObserver() throws {
        for (pack, close) in [(#"\vbox"#, ""), (#"\vtop"#, ""), (#"\vbox{\vtop"#, "}")] {
            let source = #"""
            \documentclass{probe}\begin{document}
            \font\one=ptmrc8t at 10pt \one \lpcode\font65=125
            \font\two=pplr8t at 10pt \two
            \setbox2=\#(pack){\pdfprotrudechars=0 \noindent A.\par
                \pdfprotrudechars=2 \noindent A.\par
                \one \noindent A.\par}\#(close)
            \box2
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                func run(_ metrics: [String: Data], input: String) throws -> PageDocument {
                    try Baren.compileProject(entry: "test.tex", files: ["test.tex": input, "probe.cls": t1Probe],
                        byteFiles: [:], stockT1Metrics: metrics, maxPasses: 1, fontProfile: .computerModern,
                        engineProfile: profile).document
                }
                let x = rows(try run([:], input: source)).compactMap(\.first)
                let origin = try XCTUnwrap(x.first)
                XCTAssertEqual(x.map { $0 - origin }, [0, 0, -81920], pack)
                // A font at the edge is observed even if no code was assigned to that font.
                let conflict = ["pplr8t": Data(PackageResources.ptmrc8t_tfm)]
                let inactive = source.replacingOccurrences(of: #"\pdfprotrudechars=2"#, with: #"\pdfprotrudechars=0"#)
                XCTAssertNoThrow(try run(conflict, input: inactive))
                XCTAssertThrowsError(try run(conflict, input: source)) {
                    XCTAssertTrue(String(describing: $0).contains("Conflicting pplr8t.tfm"), "\($0)")
                }
            }
        }
    }

    func testMetricChecksAreIndependentForEqualSizeT1InstancesAndCachedAbsence() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \font\one=ptmrc8t at 10pt \one \lpcode\font65=125
        \font\two=pplr8t at 10pt \two \pdfprotrudechars=2 \noindent A.\par
        \end{document}
        """#
        var cache = BarenCompilationCache()
        let first = Data(PackageResources.ptmrc8t_tfm), second = Data(PackageResources.pplr8t_tfm)
        func run(_ evidence: [String: Data], _ local: [String: Data] = [:]) throws {
            _ = try cache.compileProject(entry: "test.tex", files: ["test.tex": source, "probe.cls": t1Probe],
                byteFiles: local, stockT1Metrics: evidence, maxPasses: 1, fontProfile: .computerModern, engineProfile: .pdfTeX)
        }
        try run(["ptmrc8t": first])
        try run(["ptmrc8t": first])
        XCTAssertTrue(cache.reusedLastCompilation)
        // The second font is checked at the actual edge, without an assignment.
        XCTAssertThrowsError(try run(["ptmrc8t": first, "pplr8t": first])) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting pplr8t.tfm"), "\($0)")
        }
        try run(["ptmrc8t": first, "pplr8t": second])
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertThrowsError(try run(["ptmrc8t": first, "pplr8t": second], ["pplr8t.tfm": first])) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting pplr8t.tfm"), "\($0)")
        }
    }

    func testStoppedReplayRetainsAllNamedT1EvidenceIncludingTheConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dist = root.appendingPathComponent("profile")
        let project = root.appendingPathComponent("project")
        for dir in [project, dist.appendingPathComponent("tex")] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let source = #"""
        \documentclass{probe}\begin{document}
        \font\one=ecrm1095 at 10.95pt \lpcode\one65=125
        \font\three=ecbi1095 at 10.95pt \lpcode\three65=125
        \font\two=pplr8t \lpcode\two65=200
        \noindent A.\par\end{document}
        """#
        try source.write(to: project.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
        try t1Probe.write(to: project.appendingPathComponent("probe.cls"), atomically: true, encoding: .utf8)
        let bytes = Data(PackageResources.ecrm1095_tfm)
        let boldItalic = Data(PackageResources.ecbi1095_tfm)
        for (path, metric) in [
            ("fonts/tfm/jknappen/ec/ecrm1095.tfm", bytes), ("fonts/tfm/jknappen/ec/ecbi1095.tfm", boldItalic),
            ("fonts/tfm/adobe/palatino/pplr8t.tfm", bytes)
        ] {
            let file = dist.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try metric.write(to: file)
        }
        let (stop, original) = try StoppedProject.capture(entry: "test.tex", root: project, texmf: dist, maxPasses: 1,
                                                          fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertTrue(original.contains("Conflicting pplr8t.tfm"), original)
        XCTAssertNil(stop.project.stockTimesMetric)
        XCTAssertEqual(stop.project.stockT1Metrics, ["ecrm1095": bytes, "ecbi1095": boldItalic, "pplr8t": bytes])
        XCTAssertEqual(try stop.replay(), original)
    }

    func testTimesLayoutRequiresMetricObservation() throws {
        let files = ["test.tex": #"""
        \documentclass{probe}
        \begin{document}
        \lpcode\font65=175 \font\Times=ptmr8t \Times
        \pdfprotrudechars=2 \noindent I\par
        \end{document}
        """#, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#]
        let options = try ProjectInputs(files: files, stockTimesMetric: Data(PackageResources.ptmb8t_tfm))
        // No Times code assignment: the metric must be checked at the actual
        // Times paragraph edge in the live builder (including zero Times codes).
        XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", project: options, maxPasses: 1,
            fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Conflicting ptmr8t.tfm"), "\($0)")
        }
        let job = EngineJob(project: try ProjectInputs(files: files), fontProfile: .computerModern, engineProfile: .dvi)
        let result = try job.run("test.tex")
        var layout = try ParagraphLayout.start(profile: .computerModern)
        XCTAssertThrowsError(try layout.build(result)) {
            XCTAssertTrue(String(describing: $0).contains("requires its document metric observation"), "\($0)")
        }
    }

    func testASCIICaseConversionKeepsTheKernAndLigatureBoundaries() throws {
        // latex, ptmr8t at 10pt. A and V kern inside a group but not
        // across its boundary. The same distinction applies to fi.
        let source = ##"""
        \documentclass{article}\pagestyle{empty}
        \begin{document}
        \font\F=ptmr8t at 10pt\F
        \lpcode\font65=125 \rpcode\font46=200
        \hsize=55pt \parindent=0pt \pdfprotrudechars=2
        \noindent \MakeUppercase{a}V\par
        \noindent A\MakeUppercase{v}\par
        \noindent \MakeUppercase{av}\par
        \noindent \count8=1\MakeUppercase{a}V\par
        \edef\A{\MakeUppercase{a}}\noindent \A V\par
        \noindent \MakeUppercase{a\hskip 1em\relax b.}\par
        \makeatletter
        \noindent {\@@text@case@aux{upper}{}{a}}V\par
        \noindent \@@text@case@aux{upper}{}{a\hskip 1em\relax b.}\par
        \makeatother
        \noindent \MakeLowercase{F}i.\par
        \noindent f\MakeLowercase{I}.\par
        \noindent \MakeLowercase{FI}.\par
        \lpcode\font38=100 \rpcode\font38=250
        \noindent \MakeUppercase{\&av}\par
        \noindent \MakeUppercase{a\%v}\par
        \noindent \MakeUppercase{a\#v}\par
        \lpcode\font37=150 \lpcode\font35=200
        \noindent \MakeUppercase{\%a}\par
        \noindent \MakeUppercase{\#a}\par
        \leftskip=0pt plus 1fil\parfillskip=0pt
        \noindent \MakeUppercase{a\&}\par
        \pdfprotrudechars=0 \noindent X\par
        \end{document}
        """##
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                                    texmf: ReferenceTeX.current.distribution(),
                                                    fontProfile: .computerModern, engineProfile: profile).document
            let runs = document.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.dropFirst(18).first?.xSP)
            XCTAssertEqual(runs.prefix(10).map { $0.xSP - origin },
                           [-81920, 391248, -81920, 391248, -81920, 302775, -81920, 391248, -81920, 391248])
            // Both the public command and the kernel helper must keep
            // the full 1em after A (473168 + 655360sp between origins).
            XCTAssertEqual(runs.dropFirst(10).prefix(8).map { $0.xSP - origin },
                           [-81920, 1046608, 1483728, -81920, 391248, -81920, 1046608, 1483728])
            XCTAssertEqual(runs.dropFirst(18).compactMap(\.texSlot),
                           [102, 105, 46, 102, 105, 46, 28, 46, 38, 65, 86, 65, 37, 86, 65, 35, 86,
                            37, 65, 35, 65, 65, 38, 88])
            XCTAssertEqual(runs.dropFirst(26).prefix(13).map { $0.xSP - origin },
                           [-65536, 444327, 829022, -81920, 391248, 937160, -81920, 391248, 718928,
                            -98304, 447608, -131072, 196608])
            let rightOrigin = try XCTUnwrap(runs.last?.xSP)
            XCTAssertEqual(runs.suffix(3).map { $0.xSP - rightOrigin }, [-346023, 127145, 0])
        }
    }

    func testStockSmallCapsInsideCaseConvertedT1Marks() throws {
        let source = #"""
        \documentclass{article}\usepackage[T1]{fontenc}
        \renewcommand{\rmdefault}{ppl}\pagestyle{empty}
        \begin{document}
        \rmfamily{\scshape \lpcode\font97=150 \lpcode\font65=200}\lpcode\font65=125 \rpcode\font46=200
        \hsize=130pt \parindent=0pt \pdfprotrudechars=2
        \noindent \MakeUppercase{A \textsc{bb} C.}\par
        \noindent \MakeLowercase{A \textsc{bb} C.}\par
        \noindent \MakeUppercase{\textsc{a}B}\par
        \noindent \MakeLowercase{\textsc{a}B}\par
        \makeatletter
        \noindent \@@text@case@aux{upper}{}{A \textsc{bb} C.}\par
        \makeatother
        \pdfprotrudechars=0 \noindent X\par
        \end{document}
        """#
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let document = try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                                    texmf: ReferenceTeX.current.distribution(),
                                                    fontProfile: .computerModern, engineProfile: profile).document
            let runs = document.pages.flatMap(\.runs)
            let origin = try XCTUnwrap(runs.last?.xSP)
            XCTAssertEqual(runs.compactMap(\.texSlot), [65, 66, 66, 67, 46, 97, 98, 98, 99, 46,
                                                     65, 66, 97, 98, 65, 66, 66, 67, 46, 88])
            let upper: [Int64] = [-81920, 591783, 1024975, 1622007, 2086655]
            let lower: [Int64] = [0, 491520, 844095, 1360510, 1651486]
            let atEdge: [Int64] = [-131072, 411559, -98304, 342096]
            XCTAssertEqual(runs.map { $0.xSP - origin }, upper + lower + atEdge + upper + [0])
        }
    }

    func testUnverifiedCaseConversionDoesNotClaimNewTimesEdges() throws {
        let setup = #"\font\Times=ptmr8t \Times"#
        let keys = #"\lpcode\font223=175 \lpcode\font255=-499 \rpcode\font223=175"#
        let lateKeys = #"\pdfprotrudechars=2 \lpcode\font223=175 \lpcode\font255=-499"#
        let macro = #"\MakeUppercase{\ss}"#
        func compile(_ body: String, t1: Bool = true) throws -> PageDocument {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let source = #"""
            \documentclass{article}
            \#(t1 ? #"\usepackage[T1]{fontenc}"# : "")
            \pagestyle{empty}
            \begin{document}
            \#(body)
            \end{document}
            """#
            try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
            return try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1, texmf: ReferenceTeX.current.distribution(),
                                            fontProfile: .computerModern, engineProfile: .dvi).document
        }
        for body in [
            "\(setup) \(keys) \(#"\protected\def\textsc#1{#1}\pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{\textsc{A}}B\par"#)",
            "\(setup) \(keys) \(#"\expandafter\def\csname l_text_case_exclude_arg_tl\endcsname{\textsc}\pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{A\textsc{A}}B\par"#)",
            "\(setup) \(keys) \(#"\expandafter\def\csname textsc \endcsname#1{#1}\pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{\textsc{A}}B\par"#)",
            "\(setup) \(keys) \(#"\chardef\&=65 \pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{\&}A\par"#)",
            "\(setup) \(keys) \(#"\protected\def\&{A}\pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{\&}A\par"#)",
            "\(setup) \(keys) \(#"\pdfprotrudechars=1 \noindent%"#)\n\(macro)%\n\(#"A\par"#)",
            "\(setup) \(keys) \(#"\pdfprotrudechars=1 \noindent%"#)\n\(#"\MakeUppercase{ß}"#)%\n\(#"A\par"#)",
            "\(setup) \(#"\noindent"#)\n\(macro)\n\(lateKeys) A\(#"\par"#)",
            "\(setup) \(keys) \(#"\pdfprotrudechars=2 \noindent A.\par\newpage \pdfprotrudechars=0"#)\n\(macro)\n\(#"\noindent A\par"#)"
        ] {
            XCTAssertThrowsError(try compile(body), body) {
                XCTAssertTrue(String(describing: $0).contains("test.tex:6:"), "\($0)")
                XCTAssertTrue(String(describing: $0).contains("Times margin protrusion with LaTeX text case conversion"), "\($0)")
            }
        }
        // Neither edge of this formula has a nonzero code. The
        // provenance check applies to the selected T1 face regardless.
        let local = #"\ttfamily\lpcode\font88=125 \pdfprotrudechars=2 \noindent $\fam0\textfont0\font A$\par"#
        let conversion = #"\pdfprotrudechars=0\noindent\MakeUppercase{\ss}\par"#
        for body in [local + conversion, conversion + local] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("margin protrusion with LaTeX text case conversion"), "\($0)")
            }
        }
        for face in ["pplr8t", "pplrc8t", "ptmrc8t", "ecrm1095", "ecsl1095"] {
            let base = #"\font\test=\#(face) at 10.95pt \test \lpcode\font65=125"#
            let active = #"\pdfprotrudechars=2 \noindent A.\par"#
            let conversion = #"\noindent\MakeUppercase{\ss}\par"#
            let nested = #"\setbox2=\vbox{\vtop{\#(active)}}\box2"#
            for input in [conversion + base + active, base + active + conversion,
                          conversion + base + nested, base + nested + conversion] {
                XCTAssertThrowsError(try compile(input)) {
                    XCTAssertTrue(String(describing: $0).contains("margin protrusion with LaTeX text case conversion"), "\(face): \($0)")
                }
            }
            XCTAssertNoThrow(try compile(base + conversion))
            let ascii = #"\noindent\MakeUppercase{a\hskip 1em\relax b.}\par"#
            XCTAssertNoThrow(try compile(ascii + base + nested + ascii))
        }
        let caseWithoutProtrusion = try compile("\(setup) \(keys) \(#"\pdfprotrudechars=0 \noindent"#) \(macro) A\(#"\par"#)")
        XCTAssertEqual(caseWithoutProtrusion.pages.first?.runs.first?.texSlot, 255)
        let explicitUpper = try compile("\(setup) \(keys) \(#"\pdfprotrudechars=2 \noindent \char223A\par"#)")
        XCTAssertEqual(explicitUpper.pages.first?.runs.first?.texSlot, 223)
        let oldFont = try compile(#"\lpcode\font65=175 \pdfprotrudechars=2 \noindent \MakeUppercase{ab}\par"#, t1: false)
        XCTAssertEqual(oldFont.pages.first?.runs.first?.texSlot, 65)
    }

    func testNonzeroIndentBoxStopsTheLeftEdgeSearch() throws {
        // pdfTeX article: 15pt indent, no indent, then a 0pt indent box.
        let doc = try compile("21-t1-indent")
        XCTAssertEqual(rows(doc), [
            [9_782_559, 10_255_727], [8_733_983, 9_207_151], [8_733_983, 9_207_151]
        ])
    }

    func testTimesProtrusionRetainsUnmodeledGeometryAndFontGuards() throws {
        let samples: [(String, String)] = [
            (#"\lpcode\font-1=9 \noindent A\par"#, "eight-bit character code"),
            (#"\rpcode\font256=9 \noindent A\par"#, "eight-bit character code"),
            (#"\font\Other=ptmr7t \lpcode\Other65=9 \noindent A\par"#, "font protrusion codes are supported"),
            (#"\font\Other=ptmbo8t \lpcode\Other65=9 \noindent A\par"#, "font protrusion codes are supported"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \parindent=-3pt \indent AB\par"#, "ordinary roman"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \noindent A\discretionary{\kern0pt}{}{}A\par"#, "ordinary roman"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \noindent \'bA\par"#, "ordinary roman"),
            (#"\lpcode\font141=100 \pdfprotrudechars=1 \noindent \char141 A\par"#, "Original PSNFSS virtual font has no glyph")
        ]
        for (body, expected) in samples {
            let source = #"""
            \documentclass{article}
            \usepackage[T1]{fontenc}
            \renewcommand{\rmdefault}{ptm}
            \pagestyle{empty}
            \begin{document}
            \#(body)
            \end{document}
            """#
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            try source.write(to: root.appendingPathComponent("test.tex"), atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", root: root, maxPasses: 1,
                                  texmf: try ReferenceTeX.current.distribution(), fontProfile: .computerModern,
                                  engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains(expected), "\(body): \($0)")
            }
        }
    }

    func testLaterPassesKeepProtrusionWhenTheWordsDoNotSplit() throws {
        let cases: [(String, [[Int64]])] = [
            (#"\pretolerance=-1 \noindent AB\par"#, [[-65_536, 425_985]]),
            (#"\hsize=10pt \noindent AAAAA\par"#, [[-65_536, 425_985, 917_506, 1_409_027, 1_900_548]]),
            (#"\hsize=20pt \emergencystretch=20pt \tolerance=100 \noindent A A A A A A\par"#,
             [[-65_536, 819_199], [-65_536, 819_199], [-65_536, 644_438]]),
            (#"\hsize=30pt \parindent=3pt \pretolerance=-1 \indent A A A A A A A A\par"#,
             [[196_608, 835_583, 1_474_559], [-65_536, 704_512, 1_474_559], [-65_536, 644_438]])
        ]
        for (body, expected) in cases {
            let source = #"""
            \documentclass{probe}
            \begin{document}
            \noindent B\par
            \lpcode\font65=100 \pdfprotrudechars=2
            \#(body)
            \end{document}
            """#
            let doc = try Baren.compileProject(entry: "test.tex", files: ["test.tex": source,
                                       "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\pagestyle{empty}"#],
                                       maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi).document
            let lines = rows(doc)
            let left = try XCTUnwrap(lines.first?.first)
            XCTAssertEqual(lines.dropFirst().map { $0.map { $0 - left } }, expected, body)
        }
    }

    func testGlueAfterEmptyDiscretionaryKeepsItsOwnPenaltyAndGlyphEdge() throws {
        // Coordinates from LaTeX, relative to X. When the discretionary
        // itself is forbidden, the following space can still end the line.
        let cases: [(Int, Int, String, [[Int64]])] = [
            (16, 10_000, "- ", [[-65_536, 582_177, 1_063_868], [-147_456, 629_145],
                                [-65_536, 416_155, 761_311, 1_243_002]]),
            (21, 10_000, #"- \nobreak\hskip1pt "#, [[-65_536, 881_459, 1_382_810], [-147_456, 956_825],
                                                      [-65_536, 425_985, 841_046, 1_332_567]]),
            (21, -10_000, "- ", [[-65_536, 881_459, 1_382_810], [-147_456, 956_825],
                                 [-65_536, 435_815], [-65_536, 425_985]])
        ]
        for (width, penalty, pair, positions) in cases {
            let source = #"""
            \font\F=cmr10 \F
            \lpcode\font65=100 \lpcode\font66=225 \rpcode\font65=125 \rpcode\font45=350 \rpcode\font46=250
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=\#(width)pt
            \exhyphenpenalty=\#(penalty) \spaceskip=3pt plus 2pt minus 1pt \tolerance=500 \emergencystretch=5pt
            \noindent A A\#(pair)B A A- A.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\bye
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                             fontProfile: .computerModern, engineProfile: engine)
                let lines = rows(doc)
                let origin = try XCTUnwrap(lines.last?.first)
                XCTAssertEqual(lines.dropLast().map { $0.map { $0 - origin } }, positions)
            }
        }
    }

    func testForbiddenPenaltyAndWriteAfterTwoSentenceSpacesKeepTheLastLine() throws {
        let dist = try ReferenceTeX.current.distribution()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = #"""
        \documentclass{article}\pagestyle{empty}
        \begin{document}
        \lpcode\font65=125 \rpcode\font46=200
        \pdffontexpand\font 20 20 1 autoexpand\relax
        \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1
        \hsize=65pt \linewidth=\hsize \parindent=0pt
        \noindent A test. The text is a. \setcounter{figure}{1} \nobreak\write16{PFX:out}\par
        \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
        \end{document}
        """#
        try source.write(to: dir.appendingPathComponent("main.tex"), atomically: true, encoding: .utf8)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compileProject(entry: "main.tex", root: dir, maxPasses: 1, texmf: dist,
                fontProfile: .computerModern, engineProfile: profile).document
            let runs = doc.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first)
            // Reference LaTeX DVI, including the line after the delayed write.
            XCTAssertEqual(runs.suffix(5).map(\.text).joined(), "isa.X")
            XCTAssertEqual(runs.suffix(5).map { $0.xSP - first.xSP }, [81920, 263965, 740921, 1068602, 81920])
            XCTAssertEqual(runs.suffix(2).map { $0.ySP - first.ySP }, [786432, 1572864])
            XCTAssertEqual(doc.messages.filter { $0 == "PFX:out" }.count, 1)
        }
    }

    func testTwoSentenceSpacesBeforeAWriteCanTriggerFontContraction() throws {
        // At 14 pt the second sentence space changes the expansion of
        // the preceding glyphs. Both LaTeX DVI cases keep X on line two.
        for (separator, period) in [(" ", 327_681), (#" \setcounter{page}{1} "#, 321_127)] {
            let input = #"""
            \documentclass{baren}\pagestyle{empty}\begin{document}
            \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1
            \hsize=14pt \parindent=0pt \baselineskip=12pt \parskip=0pt
            \noindent a.\#(separator)\nobreak\write16{PFX:out}\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input],
                                       fontProfile: .computerModern, engineProfile: .pdfTeX)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "a.X")
            let dot = try XCTUnwrap(runs.first { $0.text == "." })
            let first = try XCTUnwrap(runs.first)
            XCTAssertEqual(dot.xSP - first.xSP, Int64(period))
            XCTAssertEqual(runs.last?.ySP, first.ySP + 12 * 65536)
            XCTAssertEqual(doc.messages.filter { $0 == "PFX:out" }.count, 1)
        }
    }

    func testProtrusionStartsAtTheFirstGlyphAfterASpaceAndForbiddenPenalty() throws {
        // The space before the penalty can end a line. The control space
        // following it contributes only when the first space is retained.
        let cases: [(Int, Int, [[Int64]])] = [
            (22, 0, [[-65_536, 1_032_191], [-147_456, 1_032_191], [-65_536, 425_985]]),
            (22, 2, [[-65_536, 1_022_361], [-147_456, 1_022_361], [-65_536, 425_985]]),
            (29, 0, [[-65_536, 598_918, 1_436_329], [-65_536, 622_593, 1_114_114]]),
            (29, 2, [[-65_536, 598_739, 1_445_613], [-65_536, 622_593, 1_114_114]])
        ]
        for (width, adjust, positions) in cases {
            let source = #"""
            \font\F=cmr10 \F
            \lpcode\font65=100 \lpcode\font66=225 \rpcode\font65=125 \rpcode\font46=250
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=\#(adjust) \pretolerance=-1 \hsize=\#(width)pt
            \spaceskip=3pt plus 2pt minus 1pt \tolerance=500 \emergencystretch=5pt
            \noindent A A \nobreak\ B A A.\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par\bye
            """#
            for engine in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                             fontProfile: .computerModern, engineProfile: engine)
                let lines = rows(doc)
                let origin = try XCTUnwrap(lines.last?.first)
                XCTAssertEqual(lines.dropLast().map { $0.map { $0 - origin } }, positions)
            }
        }
    }

    func testUnsupportedProfilesAndMaterialAreNotSilentlyAccepted() throws {
        let boundary: [(String, String)] = [
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \noindent A\discretionary{-}{C}{}B\par"#,
             "requires ordinary roman"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \setbox0=\vbox{\noindent AB\par\global\setbox1=\lastbox}\noindent\unhbox1\par"#,
             "Missing unpacked horizontal box material"),
            (#"\lpcode\font65=100 \pdfprotrudechars=2 \font\foreign=cmtt10 \foreign \noindent AB\par"#,
             "unsupported margin protrusion edge in font cmtt10"),
            (#"\lpcode\font256=5 \noindent AB\par"#, "eight-bit character code"),
            (#"\advance\lpcode\font65 by 1 \noindent AB\par"#, "register"),
            (#"\lpcode\font65=100 \pdfprotrudechars=1 \noindent A\discretionary{-}{C}{}B\par"#, "requires ordinary roman"),
            (#"\lpcode\font65=100 \pdfprotrudechars=1 \setbox0=\vbox{\noindent AB\par\global\setbox1=\lastbox}\noindent\unhcopy1\par"#,
             "Missing unpacked horizontal box material")
        ]
        for (body, expected) in boundary {
            let source = #"""
            \documentclass{probe}
            \begin{document}
            \#(body)
            \end{document}
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "test.tex", files: ["test.tex": source,
                                      "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#],
                                      maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).localizedCaseInsensitiveContains(expected), "\(body): \($0)")
            }
        }
    }
}
