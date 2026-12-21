import Foundation
import XCTest
import BarenCore

final class ReaderPageLayoutTests: XCTestCase {
    private let proof = ReaderPageLayout(paperWidthMM: 90, paperHeightMM: 66,
                                         marginsMM: .init(top: 10, right: 10, bottom: 8, left: 10))
    private func scaledPoints(mm: Double) -> Int64 { Int64((mm * 72.27 / 25.4 * 65_536).rounded()) }

    private func lineCount(_ doc: PageDocument) -> Int {
        doc.pages.reduce(0) { $0 + Set($1.runs.filter { $0.role == "body" }.map(\.ySP)).count }
    }

    func testLocalListMarginDoesNotMoveTheReadingFrame() throws {
        let layout = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12.5),
                                      textScalePercent: 137)
        let source = #"\documentclass{baren}\begin{document}\noindent A\par{\leftmargin=0pt\noindent B\par}\noindent C\par\end{document}"#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source], readerLayout: layout)
        let rows = result.pages.flatMap(\.runs).filter { ["A","B","C"].contains($0.text) }
        XCTAssertEqual(rows.map(\.text), ["A","B","C"])
        for run in rows { XCTAssertEqual(Double(run.xSP), 12.5 * 72.27 / 25.4 * 65_536, accuracy: 2) }
    }

    func testMarginsAndTextSizeIndependentlyReflowLinesPagesAndReferences() throws {
        let words = Array(repeating: "WORDS", count: 110).joined(separator: " ")
        let source = #"\documentclass{baren}\newcounter{example}\begin{document}\pageref{end}\par "# +
            words + #"\par\refstepcounter{example}\label{end}Last\end{document}"#
        let files = ["main.tex": source]
        var large = proof
        large.textScalePercent = 150
        var narrow = proof
        narrow.marginsMM.left = 25
        narrow.marginsMM.right = 25

        let results = try [proof, large, narrow].map {
            try Baren.compileProject(entry: "main.tex", files: files, readerLayout: $0)
        }
        let documents = results.map(\.document)
        XCTAssertEqual(documents.map { $0.pages.count }, [3, 6, 6])
        XCTAssertEqual(documents.map(lineCount), [30, 39, 57])
        for (request, result) in zip([proof, large, narrow], results) {
            let pages = result.document.pages
            XCTAssertEqual(result.auxiliary.status, .stable)
            XCTAssertEqual(result.auxiliary.passes, 2)
            XCTAssertEqual(result.auxiliary.unresolved, [])
            XCTAssertTrue(result.auxiliary.files["main.aux"]?.contains("{{1}{\(pages.count)}") == true)
            XCTAssertEqual(pages.last?.anchors.map(\.id), ["end"])
            XCTAssertEqual(pages.first?.runs.first { $0.role == "body" }?.text, String(pages.count))
            XCTAssertTrue(pages.allSatisfy { $0.widthSP == scaledPoints(mm: 90) && $0.heightSP == scaledPoints(mm: 66) })
            let body = pages.flatMap(\.runs).filter { $0.role == "body" }
            XCTAssertTrue(body.allSatisfy { $0.sizeSP == 10 * 65_536 * Int64(request.textScalePercent) / 100 })
            XCTAssertEqual(body.filter { $0.text == "WORDS" }.count, 110)
            XCTAssertEqual(try XCTUnwrap(body.map(\.xSP).min()), scaledPoints(mm: request.marginsMM.left), accuracy: 1)
            XCTAssertLessThanOrEqual(try XCTUnwrap(body.map { $0.xSP + $0.advanceSP }.max()),
                                     scaledPoints(mm: request.paperWidthMM - request.marginsMM.right) + 1)
        }
        let original = try Baren.compile(entry: "main.tex", files: files)
        let explicit = try Baren.compile(entry: "main.tex", files: files, readerLayout: nil)
        XCTAssertEqual(try Baren.json(original), try Baren.json(explicit))
    }

    func testContentScalingPreservesFontRolesMathPaintOrderAndLinkDestinations() throws {
        // Double both the physical sheet and the scale. The typesetter must see
        // the same measure and the resulting physical output must be exactly 2×.
        let ordinary = ReaderPageLayout(paperWidthMM: 101.6, paperHeightMM: 101.6,
                                        marginsMM: .init(top: 12.7, right: 12.7, bottom: 12.7, left: 12.7))
        let doubled = ReaderPageLayout(paperWidthMM: 203.2, paperHeightMM: 203.2,
                                       marginsMM: .init(top: 25.4, right: 25.4, bottom: 25.4, left: 25.4),
                                       textScalePercent: 200)
        let source = #"\documentclass{baren}\begin{document}\href{#target}{Visit}\par A $\frac{a}{b}$ term.\newpage\label{target}Target\end{document}"#
        for profile in [BarenFontProfile.bundled, .computerModern] {
            let input = ["main.tex": source]
            let normal = try Baren.compile(entry: "main.tex", files: input, fontProfile: profile, readerLayout: ordinary)
            let large = try Baren.compile(entry: "main.tex", files: input, fontProfile: profile, readerLayout: doubled)
            XCTAssertEqual(normal.pages.count, 2)
            XCTAssertEqual(normal.pages.count, large.pages.count)
            XCTAssertFalse(normal.pages[0].rules.isEmpty)
            XCTAssertFalse(normal.pages[1].anchors.isEmpty)
            for (a, b) in zip(normal.pages, large.pages) {
                XCTAssertEqual(a.paintOrder, b.paintOrder)
                XCTAssertEqual(a.runs.count, b.runs.count)
                XCTAssertEqual(a.rules.count, b.rules.count)
                XCTAssertEqual(a.anchors.count, b.anchors.count)
                for (x, y) in zip(a.runs, b.runs) {
                    XCTAssertEqual(x.text, y.text)
                    XCTAssertEqual(x.link, y.link)
                    XCTAssertEqual(x.texFont, y.texFont)
                    XCTAssertEqual(x.texSlot, y.texSlot)
                    XCTAssertEqual(x.source, y.source)
                    XCTAssertEqual(x.role, y.role)
                    XCTAssertEqual(x.sizeSP * 2, y.sizeSP)
                    XCTAssertEqual(x.advanceSP * 2, y.advanceSP)
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                    XCTAssertEqual(x.glyphOffsetsSP?.map { $0 * 2 }, y.glyphOffsetsSP)
                }
                for (x, y) in zip(a.rules, b.rules) {
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                    XCTAssertEqual(x.widthSP * 2, y.widthSP)
                    XCTAssertEqual(x.heightSP * 2, y.heightSP)
                }
                for (x, y) in zip(a.anchors, b.anchors) {
                    XCTAssertEqual(x.id, y.id)
                    XCTAssertEqual(x.xSP * 2, y.xSP)
                    XCTAssertEqual(x.ySP * 2, y.ySP)
                }
            }
        }
    }

    func testFractionalScaleRoundsTheAbsoluteOriginsOfBundledGroupedGlyphsOnce() throws {
        let base = ReaderPageLayout(paperWidthMM: 100, paperHeightMM: 100,
                                    marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10))
        let larger = ReaderPageLayout(paperWidthMM: 113, paperHeightMM: 113,
                                      marginsMM: .init(top: 11.3, right: 11.3, bottom: 11.3, left: 11.3),
                                      textScalePercent: 113)
        let source = ["p.tex": #"\documentclass{baren}\begin{document}\noindent Typesetting words\end{document}"#]
        let plain = try Baren.compile(entry: "p.tex", files: source, readerLayout: base)
        let zoom = try Baren.compile(entry: "p.tex", files: source, readerLayout: larger)
        let before = plain.pages[0].runs, after = zoom.pages[0].runs
        XCTAssertEqual(before.map(\.text), after.map(\.text))
        XCTAssertTrue(before.contains { ($0.glyphOffsetsSP?.count ?? 0) > 2 })
        for (a, b) in zip(before, after) {
            let expected = try XCTUnwrap(a.glyphOffsetsSP).map { ((a.xSP + $0) * 113 + 50) / 100 }
            XCTAssertEqual(try XCTUnwrap(b.glyphOffsetsSP).map { b.xSP + $0 }, expected)
        }
    }

    func testFractionalMillimetersAndWholePercentReachBodyMacros() throws {
        let request = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                       marginsMM: .init(top: 12.5, right: 15, bottom: 11, left: 6.35),
                                       textScalePercent: 113)
        let files = ["main.tex": #"""
        \documentclass{baren}
        \AtBeginDocument{\ifdim\textwidth=\hsize\else\errmessage{wrong measure}\fi
        \ifdim\textwidth=\linewidth\else\errmessage{wrong line width}\fi
        \ifdim\vsize=\textheight\else\errmessage{wrong page goal}\fi}
        \begin{document}\noindent Text\end{document}
        """#]
        let doc = try Baren.compile(entry: "main.tex", files: files, readerLayout: request)
        let page = try XCTUnwrap(doc.pages.first)
        let run = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(run.sizeSP, 740_557)
        XCTAssertEqual(run.xSP, scaledPoints(mm: 6.35), accuracy: 1)
        XCTAssertEqual(page.widthSP, scaledPoints(mm: 148))
        XCTAssertEqual(page.heightSP, scaledPoints(mm: 210))
    }

    func testReaderRestoresTheFrameAfterAnEmptyBeginHookOnEveryPass() throws {
        let changes = #"""
        \headheight=14pt\topmargin=21pt\oddsidemargin=13pt\evensidemargin=15pt
        \textwidth=102pt\textheight=39pt\hsize=\textwidth\linewidth=\textwidth
        \columnwidth=\textwidth\vsize=\textheight\@colht=\textheight\@colroom=\textheight
        \ifdim\textwidth=\before
        """#
        let words = Array(repeating: "WORDS", count: 74).joined(separator: " ")
        func source(_ setup: String) -> String {
            #"""
            \documentclass{baren}\paperwidth=8.5in\paperheight=11in\newcounter{example}
            \makeatletter
            \newdimen\before
            \AtBeginDocument{\clearpage\before=\textwidth
            \#(setup)
            \gdef\witness{Verified}\else\gdef\witness{Wrong}\fi}
            \makeatother
            \begin{document}
            \noindent\witness\space\pageref{end}\par
            \#(words)\par\refstepcounter{example}\label{end}Last
            \end{document}
            """#
        }
        // Both inputs set hsize, which selects TeX line breaking even in
        // the compact built-in class, and explicitly install a page goal.
        let baseline = source(#"""
        \relax
        \hsize=\textwidth\linewidth=\textwidth
        \columnwidth=\textwidth\vsize=\textheight\@colht=\textheight\@colroom=\textheight
        \ifdim\textwidth=\before
        """#)
        let changed = source(changes)
        for (profile, scale, compact) in [(BarenEngineProfile.standard, 80, false),
                                           (.pdfTeX, 137, false), (.pdfTeX, 200, true)] {
            var layout = ReaderPageLayout(paperWidthMM: 92.7, paperHeightMM: 61.2,
                marginsMM: .init(top: 7.15, right: 8.35, bottom: 6.7, left: 9.65), textScalePercent: scale)
            layout.compactHandout = compact
            func run(_ text: String) throws -> CompilationOutput {
                try Baren.compileProject(entry: "main.tex", files: ["main.tex": text],
                                         engineProfile: profile, readerLayout: layout)
            }
            let reference = try run(baseline)
            let result = try run(changed)
            XCTAssertGreaterThan(reference.document.pages.count, 1)
            XCTAssertTrue(result.document.pages[0].runs.contains { $0.text.contains("Verified") })
            XCTAssertEqual(result.auxiliary.status, .stable)
            XCTAssertEqual(result.auxiliary.passes, reference.auxiliary.passes)
            XCTAssertEqual(result.auxiliary.files, reference.auxiliary.files)
            XCTAssertEqual(try Baren.json(result.document), try Baren.json(reference.document))
        }
    }

    private let probeClass = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \raggedbottom\pagestyle{empty}
    """#

    func testReaderUsesTheRequestedColumnOriginsAfterClassSetup() throws {
        let changes = #"\oddsidemargin=11pt\evensidemargin=13pt\topmargin=-23pt\textwidth=312pt\textheight=305pt"#
        let request = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
            marginsMM: .init(top: 11.25, right: 14.25, bottom: 12.75, left: 16.35), textScalePercent: 137)
        for columns in [#"\onecolumn"#, #"\twocolumn"#] {
            func run(_ hook: String) throws -> PageDocument {
                let input = #"""
                \documentclass{probe}\AtBeginDocument{\#(hook)}
                \begin{document}\noindent Alpha\newpage\noindent Beta\newpage\noindent Gamma\end{document}
                """#
                return try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": probeClass + columns],
                                         fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: request)
            }
            let plain = try run("")
            let restored = try run(changes)
            XCTAssertEqual(try Baren.json(restored), try Baren.json(plain))
            let lines = restored.pages.flatMap(\.runs).filter { $0.role == "body" }
            let first = try XCTUnwrap(lines.first)
            XCTAssertEqual(first.xSP, scaledPoints(mm: 16.35), accuracy: 2)
            XCTAssertEqual(restored.pages.count, columns == #"\onecolumn"# ? 3 : 2)
            if columns == #"\twocolumn"# {
                XCTAssertEqual(lines.map(\.text).joined(), "AlphaBetaGamma")
                let second = try XCTUnwrap(lines.first { $0.text.hasPrefix("B") })
                XCTAssertGreaterThan(second.xSP, first.xSP + scaledPoints(mm: 50))
            }
        }
    }

    func testReaderLengthsMacrosAndBoxesUseTheHostMeasureInBeginHooks() throws {
        let setup = probeClass + #"\onecolumn"#
        func compile(_ changes: String, _ body: String) throws -> PageDocument {
            let source = #"""
            \documentclass{probe}\newlength\w
            \AtBeginDocument{\#(changes)
            \setlength\w{\textwidth}\edef\savedwidth{\the\textwidth}
            \setbox0=\hbox{\rule{\textwidth}{1pt}}}
            \begin{document}\noindent\#(body)\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": setup],
                                     fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: proof)
        }
        for content in [#"\parbox{\w}{ABC}"#, #"\rule{\w}{1pt}"#, #"\rule{\savedwidth}{1pt}"#, #"\copy0"#] {
            let original = try compile("", content)
            let changed = try compile(#"\textwidth=300pt"#, content)
            XCTAssertEqual(try Baren.json(changed), try Baren.json(original))
            XCTAssertFalse(changed.messages.contains { $0.contains("Overfull line") })
            if !content.contains("parbox") {
                let rule = try XCTUnwrap(changed.pages.first?.rules.first)
                XCTAssertEqual(rule.widthSP, scaledPoints(mm: 70), accuracy: 2)
            }
        }
    }

    func testReaderRejectsADeferredFigureInMarginSetup() throws {
        let setup = probeClass + #"""
        \onecolumn
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let source = #"""
        \documentclass{probe}
        \AtBeginDocument{\textwidth=300pt\begin{figure}[p]\rule{\linewidth}{1pt}\end{figure}}
        \begin{document}Text\end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": setup],
                                               fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: proof)) {
            XCTAssertTrue(String(describing: $0).contains("page margins"), String(describing: $0))
        }
    }

    func testReaderRejectsConflictingWidthsCapturedDuringMarginSetup() {
        let entry = "main.tex"
        for key in ["columnwidth", "linewidth", "hsize"] {
            let set = "\\\(key)=300pt"
            let capture = #"\setlength\w{\\#(key)}"#
            for hook in [#"\textwidth=300pt"# + set + capture, set + #"\textwidth=300pt"# + capture,
                         set + capture + #"\\#(key)=\textwidth\textwidth=300pt"#] {
                let input = #"""
                \documentclass{probe}\newlength\w
                \AtBeginDocument{\#(hook)}
                \begin{document}\noindent\rule{\w}{1pt}\end{document}
                """#
                XCTAssertThrowsError(try Baren.compile(entry: entry, files: [entry: input, "probe.cls": probeClass + #"\onecolumn"#],
                                                       fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: proof)) {
                    XCTAssertTrue(String(describing: $0).contains("page margins"), "\(hook): \($0)")
                }
            }
        }
    }

    func testReaderKeepsTheAssignmentCallbackAndAnchorsOffsets() throws {
        let input = #"""
        \documentclass{probe}\newcount\calls
        \def\called{\global\advance\calls 1\relax}
        \AtBeginDocument{\hoffset=20pt\voffset=15pt\afterassignment\called\textwidth=300pt}
        \begin{document}\typeout{calls=\the\calls}\noindent A\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": probeClass + #"\onecolumn"#],
                                    fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: proof)
        XCTAssertTrue(doc.messages.contains("calls=1"), "\(doc.messages)")
        let first = try XCTUnwrap(doc.pages.first?.runs.first { $0.text == "A" })
        XCTAssertEqual(first.xSP, scaledPoints(mm: 10), accuracy: 2)
        XCTAssertEqual(first.ySP, scaledPoints(mm: 10) + 10 * 65_536, accuracy: 2)
    }

    func testReaderRejectsAColumnGapChangeThatWouldInvalidateCapturedWidths() throws {
        let source = #"""
        \documentclass{probe}\newlength\w
        \AtBeginDocument{\textwidth=300pt\columnsep=30pt\setlength\w{\columnwidth}}
        \begin{document}\noindent\rule{\w}{1pt}\end{document}
        """#
        func run(_ columns: String) throws -> PageDocument {
            try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": probeClass + columns],
                              fontProfile: .computerModern, engineProfile: .pdfTeX, readerLayout: proof)
        }
        XCTAssertThrowsError(try run(#"\twocolumn"#)) {
            XCTAssertTrue(String(describing: $0).contains("page margins"), String(describing: $0))
        }
        let single = try XCTUnwrap(run(#"\onecolumn"#).pages.first?.rules.first)
        XCTAssertEqual(single.widthSP, scaledPoints(mm: 90) - 2 * scaledPoints(mm: 10))
    }

    func testReaderRejectsLateOrNonemptySetupAndPaperChanges() throws {
        for (hook, body, reason) in [
            (#"\textwidth=123pt X"#, "", "page margins"),
            (#"X\par\textwidth=123pt"#, "", "page margins"),
            (#"X\newpage\textwidth=123pt"#, "", "page margins"),
            (#"{\global\textheight=39pt}"#, "", "page margins"),
            (#"\paperheight=188pt"#, "", "paper size"),
            (#"\textwidth=-1pt"#, "", "Layout dimension out of range"),
            (#"\textheight=4001pt"#, "", "Layout dimension out of range"),
            (#"\textwidth=133pt"#, #"\textwidth=121pt"#, "page margins"),
        ] {
            let source = #"\documentclass{baren}\AtBeginDocument{\#(hook)}\begin{document}\#(body)Y\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: proof)) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(hook): \($0)")
            }
        }
    }

    func testUnsupportedGeometryIsReportedAndCannotAffectTheNextCompilation() throws {
        let source = #"\documentclass{baren}\begin{document}Text\end{document}"#
        var invalid = proof
        for bad in [-1, .infinity, .nan, Double.greatestFiniteMagnitude] as [Double] {
            invalid.paperWidthMM = bad
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        }
        invalid = proof
        invalid.marginsMM.top = 70
        XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        invalid = proof
        for bad in [79, 201] {
            invalid.textScalePercent = bad
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": source], readerLayout: invalid))
        }
        for (text, message) in [
            ("Plain text", "document environment"),
            (#"\documentclass{baren}\begin{document}A\newpage\textwidth=120pt B\end{document}"#, "page margins"),

            (#"\documentclass{baren}\begin{document}A\newpage\paperwidth=180pt B\end{document}"#, "paper size"),
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "p.tex", files: ["p.tex": text], readerLayout: proof)) {
                XCTAssertTrue(String(describing: $0).contains(message), String(describing: $0))
            }
        }
        let original = try Baren.compile(entry: "p.tex", files: ["p.tex": source])
        XCTAssertEqual(original.pages.first?.widthSP, 360 * 65_536)
    }
}
