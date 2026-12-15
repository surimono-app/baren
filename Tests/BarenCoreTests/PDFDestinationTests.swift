import XCTest
@testable import BarenCore

final class PDFDestinationTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let setup = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \topskip=10pt
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{empty}
        """#
        let text = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": text, "probe.cls": setup],
                                        fontProfile: .computerModern, engineProfile: profile).document
    }

    func testExpandedNameAndPositionOnTheShippedPage() throws {
        let doc = try compile(#"""
        \pdfdest name{document.1}xyz\relax
        \noindent A\pdfdest name{Mid}xyz\relax B\par
        \vskip 25pt\pdfdest name{Vert}xyz\relax
        \noindent C\newpage
        \ExplSyntaxOn
        \ifpdfprimitive\pdfdest\else\bad\fi
        \let\saved\tex_pdfdest:D
        \ExplSyntaxOff
        \def\name{P:two-2}\saved name{\name}XYZ\relax
        \noindent D
        """#)
        guard doc.pages.count == 2 else { return XCTFail("Wrong page count") }
        let first = doc.pages[0], second = doc.pages[1]
        XCTAssertEqual(first.anchors.map(\.id), ["document.1", "Mid", "Vert"])
        XCTAssertEqual(second.anchors.map(\.id), ["P:two-2"])
        let start = try XCTUnwrap(first.anchors.first)
        let mid = try XCTUnwrap(first.anchors.first { $0.id == "Mid" })
        let after = try XCTUnwrap(first.anchors.last)
        let run = try XCTUnwrap(first.runs.first)
        XCTAssertEqual(start.xSP, run.xSP)
        XCTAssertEqual(second.anchors.first?.ySP, start.ySP)
        XCTAssertLessThan(start.ySP, mid.ySP)
        XCTAssertEqual(mid.ySP, run.ySP)
        XCTAssertEqual(mid.xSP, run.xSP + run.advanceSP)
        XCTAssertEqual(after.ySP, mid.ySP + 25 * 65536)
    }

    func testHyperrefStarredNamesRemainLiteralInAnchorsAndLinks() throws {
        let doc = try compile(#"""
        \def\starname{section*.1}\def\view{XYZ}
        \pdfdest name{\starname}\view\relax
        \noindent First\pdfdest name{section.1}xyz\relax\par
        \newpage\noindent\hyperlink{section*.1}{Back}
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["section*.1", "section.1"])
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.pages.last?.runs.compactMap(\.link).first, "#section*.1")
        let bytes = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(bytes.components(separatedBy: "/Dest <73656374696f6e2a2e31>").count - 1, 2)
        XCTAssertTrue(bytes.contains("/Dest <73656374696f6e2e31>"))
    }

    func testStarDoesNotMatchAnotherNameOrBypassDestinationChecks() throws {
        let dest = #"\pdfdest name{section*.1}xyz\relax "#
        XCTAssertThrowsError(try compile(dest + #"\noindent\hyperlink{section.1}{Back}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unresolved link: #section.1"))
        }
        XCTAssertThrowsError(try compile(dest + "X" + dest + "Y")) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"))
        }
    }

    func testStarredDestinationAlphabetAndLengthLimit() throws {
        let limit = "a" + String(repeating: "*", count: 255)
        let doc = try compile("X\\pdfdest name{" + limit + "}xyz\\relax Y")
        XCTAssertEqual(doc.pages.first?.anchors.first?.id, limit)
        for suffix in [" ", "/", "(", ")", "!", String(repeating: "*", count: 255)] {
            XCTAssertThrowsError(try compile("X\\pdfdest name{a*" + suffix + "}xyz\\relax Y")) {
                XCTAssertTrue(String(describing: $0).contains("Unsupported PDF named destination"))
            }
        }
    }

    func testDestinationAloneDoesNotForceAnotherPage() throws {
        let first = try compile(#"\pdfdest name{First}xyz\relax\newpage\noindent X"#)
        XCTAssertEqual(first.pages.count, 1)
        XCTAssertEqual(first.pages.first?.anchors.map(\.id), ["First"])
        let last = try compile(#"\noindent X\newpage\pdfdest name{Last}xyz\relax"#)
        XCTAssertEqual(last.pages.count, 1)
        XCTAssertTrue(last.pages.flatMap(\.anchors).isEmpty)
        // A zero-sized box does start a page. A destination does not.
        let withBox = try compile(#"\null\pdfdest name{Box}xyz\relax"#)
        XCTAssertEqual(withBox.pages.first?.anchors.map(\.id), ["Box"])
    }

    func testUnusedBoxesAndVerticalList() throws {
        let doc = try compile(#"""
        \setbox1=\hbox{A\pdfdest name{Lost}xyz\relax}
        \setbox2=\hbox{B\pdfdest name{Used}xyz\relax C}
        \noindent X\box2 Y\par
        \vbox{\pdfdest name{Vert}xyz\relax}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["Used", "Vert"])
        XCTAssertThrowsError(try compile(#"\setbox1=\hbox{A\pdfdest name{Dup}xyz\relax B}\noindent\copy1\box1"#))
    }

    func testUnboxingVerticalDestinationsSplicesThemAtTheirGluePrefix() throws {
        let document = try compile(#"""
        \setbox0=\vbox{\pdfdest name{Before}xyz\relax
          \hbox{A}\vskip20pt\pdfdest name{Middle}xyz\relax\hbox{B}}
        \noindent X\par\unvbox0\noindent Z\par
        """#)
        let direct = try compile(#"""
        \noindent X\par\pdfdest name{Before}xyz\relax
        \nointerlineskip\hbox{A}\vskip20pt\pdfdest name{Middle}xyz\relax
        \nointerlineskip\hbox{B}\noindent Z\par
        """#)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["Before", "Middle"])
        let directPage = try XCTUnwrap(direct.pages.first)
        XCTAssertEqual(page.anchors.map(\.id), directPage.anchors.map(\.id))
        XCTAssertEqual(page.anchors.map(\.xSP), directPage.anchors.map(\.xSP))
        XCTAssertEqual(page.anchors.map(\.ySP), directPage.anchors.map(\.ySP))
        XCTAssertEqual(page.runs.map(\.text).joined(), "XABZ")
        XCTAssertEqual(page.anchors.map(\.xSP), [page.runs[0].xSP, page.runs[0].xSP])
    }

    func testOuterUnvcopyKeepsOnlyTheDestinationsActuallyShipped() throws {
        let setup = #"\setbox0=\vbox{\pdfdest name{Copy}xyz\relax\hbox{A}}\noindent X\par"#
        let doc = try compile(setup + #"\unvcopy0\ifvoid0\bad\fi\setbox0=\vbox{\pdfdest name{Unused}xyz\relax\hbox{B}}Z"#)
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["Copy"])
        XCTAssertThrowsError(try compile(setup + #"\unvcopy0\unvbox0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor"), "\($0)")
        }
    }

    func testSplitRemainderDestinationMovesToItsActualOutputPage() throws {
        let doc = try compile(#"""
        \setbox0=\vbox{\hbox{A}\penalty-10000\pdfdest name{Tail}xyz\relax\hbox{B}}
        \setbox1=\vsplit0 to16pt
        \box1\newpage\unvbox0
        \noindent\hyperlink{Tail}{Z}\par
        """#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["Tail"]])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "BZ"])
        XCTAssertEqual(doc.pages.last?.runs.last?.link, "#Tail")
        let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertEqual(dvi.components(separatedBy: "/Dest <5461696c>").count - 1, 2)
    }

    func testUnboxedDestinationsUseTheSecondColumnOfTheSamePage() throws {
        let doc = try compile(#"""
        \twocolumn
        \noindent A\par\newpage
        \setbox0=\vbox{\pdfdest name{Right}xyz\relax\hbox{B}\kern3pt
          \pdfdest name{Lower}xyz\relax\hbox{C}}
        \unvbox0
        """#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(page.anchors.map(\.id), ["Right", "Lower"])
        let a = try XCTUnwrap(page.runs.first { $0.text == "A" })
        let b = try XCTUnwrap(page.runs.first { $0.text == "B" })
        XCTAssertEqual(page.anchors.map(\.xSP), [b.xSP, b.xSP])
        XCTAssertGreaterThan(b.xSP, a.xSP)
        XCTAssertLessThan(page.anchors[0].ySP, page.anchors[1].ySP)
    }

    func testMarginsAreInertForPlainXYZButCannotBeLostUnderAMatrix() throws {
        let target = #"\pdfdest name{P}xyz\relax "#
        let plain = #"\noindent A"# + target + "B"
        let scaled = #"\noindent A\hbox to0pt{\pdfsave\pdfsetmatrix{2 0 0 2}\hbox to0pt{\kern12pt "#
            + target + #"\hss}\pdfrestore\hss}B"#
        let start = try XCTUnwrap(compile(plain).pages.first?.anchors.first)
        let end = try XCTUnwrap(compile(scaled).pages.first?.anchors.first)
        XCTAssertEqual(end.xSP - start.xSP, 24 * 65536)
        XCTAssertEqual(end.ySP, start.ySP)
        let margin = #"\pdfdestmargin=3pt\relax "#
        let same = try XCTUnwrap(compile(margin + plain).pages.first?.anchors.first)
        XCTAssertEqual(same.xSP, start.xSP)
        XCTAssertEqual(same.ySP, start.ySP)
        XCTAssertThrowsError(try compile(margin + scaled))
        XCTAssertThrowsError(try compile(scaled + margin))
        XCTAssertThrowsError(try compile(margin + plain + #"\hbox{\pdfsave\pdfsetmatrix{2 0 0 2}\pdfrestore}"#))
    }

    func testBuiltInLinksAndTargetsCannotLoseMargins() throws {
        let linkMargin = #"\let\pad\pdflinkmargin\advance\pad by 1sp\relax "#
        for link in [#"\href{https://example.com}{X}"#, #"\hypertarget{A}{Y}\hyperlink{A}{X}"#] {
            _ = try compile(#"\pdflinkmargin=0pt\relax "# + link)
            for body in [linkMargin + link, link + linkMargin, #"\setbox1=\hbox{"# + link + "}" + linkMargin] {
                XCTAssertThrowsError(try compile(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("PDF link margin"), "\(error)")
                }
            }
        }
        let matrix = #"\noindent\hbox{\pdfsave\pdfsetmatrix{2 0 0 2}\pdfrestore}"#
        let destMargin = #"\pdfdestmargin=-2pt\relax "#
        for target in [#"\hypertarget{B}{Y}"#, #"\label{B}"#] {
            _ = try compile(destMargin + target + "X")
            for body in [matrix + target + destMargin, destMargin + matrix + target, target + destMargin + matrix] {
                XCTAssertThrowsError(try compile(body)) { error in
                    XCTAssertTrue(String(describing: error).contains("PDF destination margin"), "\(error)")
                }
            }
        }
    }

    func testVerticalDestinationUsesItsOwnGluePrefix() throws {
        for saved in ["", #"\pdfsavepos"#] {
            let doc = try compile(#"\noindent A\par\vfill"# + saved + #"\pdfdest name{Last}xyz\relax\noindent B"#)
            let page = try XCTUnwrap(doc.pages.first)
            let spot = try XCTUnwrap(page.anchors.first)
            let last = try XCTUnwrap(page.runs.last)
            XCTAssertEqual(spot.ySP, last.ySP - 12 * 65536)
            XCTAssertTrue(page.rules.isEmpty)
            XCTAssertNil(page.paintOrder)
        }
        let start = try compile(#"\pdfdest name{First}xyz\relax\vspace*{24pt}\pdfdest name{After}xyz\relax X"#)
        let top = try XCTUnwrap(start.pages.first?.anchors.first)
        let after = try XCTUnwrap(start.pages.first?.anchors.last)
        XCTAssertEqual(after.ySP - top.ySP, 34 * 65536)
    }

    func testStarredSpaceKeepsEachDestinationAtItsGluePrefix() throws {
        let title = #"\pdfdest name{T}xyz\relax\noindent Title\vfill"#
        for (setup, shift) in [
            (#"\vspace*{0pt}"#, 0), (#"\vspace*{\fill}"#, 264),
            (#"\topskip=10pt plus 1fill\vspace*{2pt}"#, 265)
        ] {
            let page = try XCTUnwrap(compile(#"\pdfdest name{U}xyz\relax "# + setup + title).pages.first)
            let start = try XCTUnwrap(page.anchors.first)
            let target = try XCTUnwrap(page.anchors.last)
            let line = try XCTUnwrap(page.runs.first)
            XCTAssertEqual(target.ySP - start.ySP, Int64(10 + shift) * 65536, setup)
            XCTAssertEqual(line.ySP - target.ySP, 12 * 65536, setup)
        }
        let page = try XCTUnwrap(compile(#"""
        \pdfdest name{U}xyz\relax\vspace*{11pt plus 1fill}\pdfdest name{V}xyz\relax
        \vspace*{23pt plus 2fill}\pdfdest name{W}xyz\relax\noindent Title\vfill
        """#).pages.first)
        let y = try XCTUnwrap(page.anchors.first).ySP
        XCTAssertEqual(page.anchors.map { $0.ySP - y }, [0, 289 * 32768, 829 * 32768])
    }

    func testRunningDestinationsCannotDisappearThroughAnEmptyStyle() throws {
        for field in ["oddhead", "oddfoot"] {
            let setup = #"\makeatletter\let\dest\pdfdest\def\markhere{\dest name{F}xyz\relax}\def\@"#
                + field + #"{\markhere}\makeatother "#
            XCTAssertThrowsError(try compile(setup + "A")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed running material"), "\(error)")
            }
            for reset in [#"\pagestyle{empty}"#, #"\thispagestyle{empty}"#] {
                let doc = try compile(setup + reset + "A")
                XCTAssertEqual(doc.pages.count, 1)
                XCTAssertTrue(doc.pages.flatMap(\.anchors).isEmpty)
            }
        }
        let live = #"\makeatletter\def\ps@custom{\def\@oddfoot{\pdfdest name{F}xyz\relax F}}\makeatother"#
        XCTAssertThrowsError(try compile(live + #"\pagestyle{custom} A"#))
    }

    func testOnePageEmptyStyleChecksTheSelectedProgramAtShipout() throws {
        let change = #"\makeatletter\def\ps@empty{\def\@oddfoot{\pdfdest name{F}xyz\relax}}\makeatother "#
        let select = #"\thispagestyle{empty}"#
        let alias = #"\makeatletter\let\ps@blank\ps@empty\makeatother "#
        for body in [
            change + select, select + change,
            alias + #"\thispagestyle{blank}\makeatletter\def\ps@blank{\typeout{BAD}}\makeatother "#,
            select + #"\makeatletter\def\@empty{\pdfdest name{F}xyz\relax}\makeatother "#
        ] {
            XCTAssertThrowsError(try compile(body + "X")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed one-page empty style"), "\(error)")
            }
        }
        let selected = try compile(alias + change + #"\thispagestyle{blank}X"#)
        XCTAssertEqual(selected.pages.count, 1)
        XCTAssertTrue(selected.pages.flatMap(\.anchors).isEmpty)
        _ = try compile(change + "X")
    }

    func testCustomOnePageEmptyStyleKeepsItsCommand() throws {
        let alias = #"\let\ps@quiet\ps@empty\def\ps@empty{\def\@oddfoot{Changed}}"#
        let select = #"\makeatother\thispagestyle{quiet}"#
        let change = #"\makeatletter\def\ps@quiet{\def\@oddfoot{\pdfdest name{F}xyz\relax}}\makeatother "#
        for definition in [alias, #"\def\ps@quiet{\let\@oddhead\@empty\let\@oddfoot\@empty}"#,
                           #"\def\ps@quiet{\def\@oddhead{}\def\@oddfoot{}}"#, #"\def\ps@quiet{\ps@empty}"#] {
            let selected = #"\makeatletter"# + definition + select
            XCTAssertEqual(try compile(selected + "X").pages.count, 1)
            XCTAssertThrowsError(try compile(selected + change + "X")) { error in
                XCTAssertTrue(String(describing: error).contains("Changed one-page empty style"), "\(error)")
            }
            if definition != alias {
                _ = try compile(selected + #"\thispagestyle{empty}"# + change + "X")
            }
        }
    }

    func testTitleFieldsRespectLiveClassOptionsAndAssignmentOrder() throws {
        let setup = #"""
        \makeatletter
        \let\ifdraft\iffalse\let\ifcover\iftrue
        \def\ps@leaf{%
          \def\@oddhead{\hbox{}\pdfdest name{H}xyz\relax}\relax
          \let\@oddfoot\@empty
          \ifdraft\ifcover\def\@oddfoot{DRAFT}\else\relax\fi
          \else\ifdraft\def\@oddfoot{Unused}\fi\fi
          \ifcover\let\@oddhead=\@empty\fi}
        \makeatother\thispagestyle{leaf}
        """#
        let doc = try compile(setup + "X")
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertTrue(doc.pages.flatMap(\.anchors).isEmpty)
        for change in [#"\let\ifcover\iffalse"#, #"\let\ifdraft\iftrue"#,
                       #"\def\ps@leaf{\def\@oddhead{Y}}"#, #"\let\ifcover\ifnum"#] {
            XCTAssertThrowsError(try compile(setup + #"\makeatletter"# + change + #"\makeatother X"#))
        }
        let partial = #"\makeatletter\def\ps@leaf{\let\@oddhead\@empty}\makeatother\thispagestyle{leaf}"#
        XCTAssertThrowsError(try compile(partial + #"\makeatletter\def\@oddfoot{\pdfdest name{F}xyz\relax}\makeatother X"#))
    }

    func testUnsupportedNamesContextsAndActionsStop() throws {
        for item in [
            "num 1 xyz", "name{}xyz", "name{bad name}xyz", "name{pages}xyz",
            "name{baren-document}xyz", "name{baren-paper-style}xyz", "name{baren-document-view}xyz",
            "name{" + String(repeating: "x", count: 257) + "}xyz",
            "name{A}fit", "name{A}xyz zoom 2000", "name{A}fitr width 5pt height 4pt",
        ] {
            XCTAssertThrowsError(try compile("A\\pdfdest " + item + "\\relax B"), item)
        }
        let target = #"\pdfdest name{P}xyz\relax "#
        XCTAssertThrowsError(try compile("X" + target + "Y" + target))
        XCTAssertThrowsError(try compile("X$" + target + "$Y"))
        XCTAssertThrowsError(try compile(#"\noindent A\pdfliteral{q 1 0 0 1 10 12 cm}"# + target + #"\pdfliteral{Q}B"#))
        for format in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            XCTAssertThrowsError(try compile("A" + target, profile: format))
        }
    }
}
