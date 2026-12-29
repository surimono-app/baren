import XCTest
@testable import BarenCore

final class ClassDisplaySkipTests: XCTestCase {
    private func typeset(_ body: String, before: String = "", inClass: String = "",
                         columns: String = #"\onecolumn\raggedbottom"#,
                         engine: BarenEngineProfile = .pdfTeX,
                         font: BarenFontProfile = .computerModern) throws -> PageDocument {
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \#(columns)\pagestyle{empty}
        \#(inClass)
        """#
        let main = #"""
        \#(before)\documentclass{sample}\pagestyle{empty}
        \begin{document}\#(body)\end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": main, "sample.cls": cls],
                                 fontProfile: font, engineProfile: engine)
    }

    // pdfTeX 1.40.26, LaTeX2e 2024-11-01 patch level 2. This class
    // changes the font size but does not install the article class skips.
    func testClassCanReadAndOverrideIndividualFormatParameters() throws {
        let show = #"""
        \message{A(\the\abovedisplayskip)}\message{B(\the\belowdisplayskip)}
        \message{C(\the\abovedisplayshortskip)}\message{D(\the\belowdisplayshortskip)}
        """#
        let values = ["A(12.0pt plus 3.0pt minus 9.0pt)", "B(12.0pt plus 3.0pt minus 9.0pt)",
                      "C(0.0pt plus 3.0pt)", "D(7.0pt plus 3.0pt minus 4.0pt)"]
        for engine in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let plain = try typeset(show + "X", engine: engine)
            XCTAssertEqual(plain.messages, values)
            let changed = try typeset(show + "X", before: #"\abovedisplayskip=0pt "#,
                                      inClass: #"\belowdisplayskip=\belowdisplayshortskip"#, engine: engine)
            XCTAssertEqual(changed.messages, ["A(0.0pt)", "B(7.0pt plus 3.0pt minus 4.0pt)", values[2], values[3]])
        }
    }

    func testPartialClassDisplaySettingsPreserveTheOtherSkip() throws {
        for (settings, text, height, baseline) in [
            ("", "A A A A A A-", 3_593_556, 11_016_819),
            (#"\abovedisplayskip=4pt"#, "A A A A A A-", 3_069_268, 10_492_531),
            (#"\belowdisplayskip=5pt"#, "A A A A A A-", 3_134_804, 11_016_819),
            ("", "", 906_580, 8_657_523)
        ] {
            let doc = try typeset(#"""
            \font\F=cmr10\F
            \setbox0=\vbox{\hsize=62pt\parindent=0pt\parskip=0pt
            \baselineskip=12pt\lineskip=1pt\lineskiplimit=0pt
            \pretolerance=-1\tolerance=200\spaceskip=3pt plus 3pt
            \#(settings)
            \noindent \#(text)$$B$$\par}
            \message{HT(\number\ht0)}\box0
            """#)
            XCTAssertEqual(doc.messages, ["HT(\(height))"])
            let formula = try XCTUnwrap(doc.pages.first?.runs.last)
            XCTAssertEqual(formula.text, "B")
            XCTAssertEqual(formula.xSP, 10_566_147)
            XCTAssertEqual(formula.ySP, Int64(baseline))
        }
    }

    func testClassOptionAndBaseClassSeeTheSameSkips() throws {
        let main = #"""
        {\abovedisplayskip=8pt\global\belowdisplayskip=0pt}
        \documentclass[test]{outer}\begin{document}
        \message{Body(\the\abovedisplayskip)(\the\belowdisplayskip)}X
        \end{document}
        """#
        let outer = #"""
        \DeclareOption{test}{\message{Option(\the\abovedisplayskip)}\abovedisplayskip=4pt}
        \ProcessOptions\relax\LoadClass{inner}
        """#
        let inner = #"\message{Base(\the\abovedisplayskip)(\the\belowdisplayskip)}\belowdisplayskip=\belowdisplayshortskip"#
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": main, "outer.cls": outer, "inner.cls": inner,
        ])
        XCTAssertEqual(doc.messages, ["Option(12.0pt plus 3.0pt minus 9.0pt)", "Base(4.0pt)(0.0pt)",
                                      "Body(4.0pt)(7.0pt plus 3.0pt minus 4.0pt)"])
    }

    func testOuterClassDeterminesTheDefaultsEvenWhenItLoadsBaren() throws {
        let show = #"""
        \message{A(\the\abovedisplayskip)}\message{B(\the\belowdisplayskip)}
        \message{C(\the\abovedisplayshortskip)}\message{D(\the\belowdisplayshortskip)}
        """#
        let zero = ["A(0.0pt)", "B(0.0pt)", "C(0.0pt)", "D(0.0pt)"]
        let plain = try Baren.compile(entry: "main.tex", files: ["main.tex": show + "X"])
        XCTAssertEqual(plain.messages, zero)

        // Baren still reads an unset register as zero before the outer class.
        // pdfTeX starts at 12pt plus 3pt minus 9pt. Preserve the assignment.
        let changed = try typeset(#"\message{Early(\the\abovedisplayskip)}X"#,
                                  before: #"\advance\abovedisplayskip by 1pt "#)
        XCTAssertEqual(changed.messages, ["Early(1.0pt)"])

        for (name, font, count, pages) in [
            ("baren", BarenFontProfile.bundled, 3, 2), ("outer", .bundled, 3, 1),
            ("outer", .bundled, 7, 2), ("outer", .computerModern, 7, 2)
        ] {
            let text = Array(repeating: #"\noindent A\[x\]Z.\par"#, count: count).joined(separator: "\n")
            let main = #"""
            \documentclass{\#(name)}\pagestyle{empty}\begin{document}
            \#(show)
            \#(text)
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: [
                "main.tex": main, "outer.cls": #"\LoadClass{baren}"#,
            ], fontProfile: font)
            var messages = name == "baren" ? zero : [
                "A(12.0pt plus 3.0pt minus 9.0pt)", "B(12.0pt plus 3.0pt minus 9.0pt)",
                "C(0.0pt plus 3.0pt)", "D(7.0pt plus 3.0pt minus 4.0pt)",
            ]
            // The fourth display reaches the bottom of this short page.
            if count == 7 { messages.append("Overfull display math at main.tex:7") }
            XCTAssertEqual(doc.messages, messages)
            XCTAssertEqual(doc.pages.count, pages)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), String(repeating: "AxZ.", count: count))
        }
    }

    private let formatSkips = #"""
    \abovedisplayskip=12pt plus3pt minus9pt \belowdisplayskip=\abovedisplayskip
    \abovedisplayshortskip=0pt plus3pt \belowdisplayshortskip=7pt plus3pt minus4pt
    """#

    func testTwoFlushBottomColumnsMatchExplicitDisplaySkips() throws {
        let columns = #"\textheight=110pt\twocolumn\flushbottom"#
        let text = Array(repeating: #"\noindent A\[x\]Z.\par"#, count: 7).joined(separator: "\n")
        for font in [BarenFontProfile.bundled, .computerModern] {
            let actual = try typeset(text, columns: columns, font: font)
            let explicit = try typeset(text, inClass: formatSkips, columns: columns, font: font)
            XCTAssertEqual(actual.pages.count, 2)
            let starts = actual.pages.map { page in page.runs.filter { $0.text == "A" }.count }
            XCTAssertEqual(starts, [5, 2])
            let first = try XCTUnwrap(actual.pages.first)
            XCTAssertEqual(Set(first.runs.filter { $0.text == "A" }.map(\.xSP)).count, 2)
            XCTAssertEqual(actual.pages.map { $0.runs.map(\.text).joined() }.joined(),
                           String(repeating: "AxZ.", count: 7))
            XCTAssertEqual(actual.pages.map { $0.runs.map(\.text) }, explicit.pages.map { $0.runs.map(\.text) })
            XCTAssertEqual(actual.pages.map { $0.runs.map(\.xSP) }, explicit.pages.map { $0.runs.map(\.xSP) })
            XCTAssertEqual(actual.pages.map { $0.runs.map(\.ySP) }, explicit.pages.map { $0.runs.map(\.ySP) })
            XCTAssertEqual(actual.messages, explicit.messages)
        }
    }

    func testBundledFontAndDisplayAlignmentUseTheFormatSkips() throws {
        let settings = formatSkips
        for text in [#"A\par\[x\]B"#, #"A\par$$x$$B"#] {
            let actual = try typeset(text, font: .bundled)
            let explicit = try typeset(text, inClass: settings, font: .bundled)
            XCTAssertEqual(actual.pages.count, 1)
            let runs = try XCTUnwrap(actual.pages.first).runs
            XCTAssertEqual(runs.map(\.text).joined(), "AxB")
            // With bundled fonts a vertical \[ still uses the same short
            // skips as $$. Compare that path to an explicit assignment.
            // With Computer Modern, pdfTeX places B at 12_010_783 for \[.
            if text == #"A\par$$x$$B"# {
                XCTAssertEqual(runs.map(\.ySP), [8_865_055, 10_437_919, 11_683_103])
            }
            XCTAssertEqual(runs.map(\.ySP), explicit.pages.first?.runs.map(\.ySP))
        }
        let alignment = #"""
        \noindent A$$\halign to\displaywidth{#\hfil\cr x\cr\noalign{\penalty-10000}y\cr}$$Z.
        """#
        let doc = try typeset(alignment)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["Ax", "yZ."])
        // Absolute page coordinates in the pdfTeX DVI, including the split row.
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) },
                       [[8_865_055, 10_437_919], [8_865_055, 10_437_919, 10_437_919]])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP),
                       try typeset(alignment, inClass: settings).pages.flatMap(\.runs).map(\.ySP))
    }
}
