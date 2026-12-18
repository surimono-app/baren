import Foundation
import XCTest
@testable import BarenCore

final class PDFLinkTests: XCTestCase {
    private let start = #"\pdfstartlink attr{/Border[0 0 0]/H/I/C[1 0 0]}goto name{Hfootnote.1}\relax "#
    private let end = #"\pdfendlink "#
    private let target = #"\pdfdest name{Hfootnote.1}xyz\relax "#
    private func compile(_ body: String, reader: ReaderPageLayout? = nil,
                         profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        let setup = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\raggedbottom\pagestyle{empty}
        """#
        let source = "\\documentclass{probe}\n\\begin{document}\n" + body + "\n\\end{document}"
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": setup],
                                        fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    func testForwardDestinationUsesTheLineBoxAndTheExactGoToAction() throws {
        let document = try compile(#"\pdflinkmargin1pt\noindent ABC"# + start + "1" + end +
                                   #"Y\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        XCTAssertEqual(page.anchors.map(\.id), ["Hfootnote.1"])
        XCTAssertEqual(link.target, "Hfootnote.1")
        XCTAssertEqual(link.appearance.borderWidthBP, 0)
        XCTAssertEqual(link.appearance.highlight, "I")
        XCTAssertEqual(link.appearance.color, [1, 0, 0])
        XCTAssertTrue(page.rules.isEmpty)
        XCTAssertTrue(page.runs.allSatisfy { $0.link == nil })
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABC1YX")
        // Original pdflatex annotation /Rect at three decimal places.
        let sheet = page.mediaHeightSP ?? page.heightSP
        let values = [PageCoordinateOrigin.texPosition(link.leftSP), sheet - PageCoordinateOrigin.texPosition(link.bottomSP),
                      PageCoordinateOrigin.texPosition(link.rightSP), sheet - PageCoordinateOrigin.texPosition(link.topSP)]
        XCTAssertEqual(values.map { ($0 * 100_000 + 3_289_088) / 6_578_176 }, [154496, 706129, 161470, 714929])
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(document))
        XCTAssertEqual(decoded.pages.first?.pdfLinks, [link])
        XCTAssertThrowsError(try document.classicDVI())
    }

    func testSavedBoxCopiesUseTheirEditedDimensionsAndTheShipoutMargin() throws {
        let document = try compile(#"\pdflinkmargin4pt\setbox0=\hbox{Y"# + start + "K" + end +
            #"Z}\ht0=11pt\dp0=7pt\noindent A\copy0 B\box0 C\pdflinkmargin1pt\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let links = try XCTUnwrap(page.pdfLinks)
        let glyphs = page.runs.filter { $0.text == "K" }
        XCTAssertEqual(links.count, 2)
        XCTAssertEqual(glyphs.count, 2)
        for (link, glyph) in zip(links, glyphs) {
            XCTAssertEqual(link.leftSP, glyph.xSP - 65536)
            XCTAssertEqual(link.rightSP, glyph.xSP + glyph.advanceSP + 65536)
            XCTAssertEqual(link.topSP, glyph.ySP - 12 * 65536)
            XCTAssertEqual(link.bottomSP, glyph.ySP + 8 * 65536)
        }
        let dropped = try compile(#"\setbox0=\hbox{"# + start + "X" + end + #"}\noindent Y"#)
        XCTAssertNil(dropped.pages.first?.pdfLinks)
    }

    func testGroupedMarginAndRaisedBoxRemainSeparateFromTheSurroundingLine() throws {
        let document = try compile(#"\pdflinkmargin1pt\noindent A\vrule width0pt height20pt depth5pt"# +
            #"{\pdflinkmargin7pt\raise3pt\hbox{"# + start + "D" + end + #"}}B\par\noindent "# + target + "X")
        let page = try XCTUnwrap(document.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        let glyph = try XCTUnwrap(page.runs.first { $0.text == "D" })
        XCTAssertEqual(link.leftSP, glyph.xSP - 65536)
        XCTAssertEqual(link.bottomSP, glyph.ySP + 65536)
        XCTAssertEqual(link.bottomSP - link.topSP, 578900)
    }

    func testOuterBoxHeightEditsDoNotResizeNestedAnnotations() throws {
        let doc = try compile(#"\pdflinkmargin1pt\setbox0=\hbox{A\hbox{"# + start + "K" + end +
                              #"}}\ht0=21pt\dp0=5pt\noindent\box0\par\noindent "# + target + "X")
        let page = try XCTUnwrap(doc.pages.first)
        let link = try XCTUnwrap(page.pdfLinks?.first)
        let glyph = try XCTUnwrap(page.runs.first { $0.text == "K" })
        XCTAssertEqual(link.bottomSP - link.topSP, 578900)
        XCTAssertEqual(link.bottomSP, glyph.ySP + 65536)
    }

    func testDistinctBoxesOnTheSameBaselineNeverMergeTheirHitAreas() {
        for input in [
            start + #"\hbox{X"# + end + "}",
            #"\hbox{"# + start + #"X}\hbox{X"# + end + "}",
            #"\setbox0=\hbox{"# + start + #"X}\box0 X"# + end
        ] {
            XCTAssertThrowsError(try compile(#"\noindent "# + input + target)) {
                XCTAssertTrue(String(describing: $0).contains("PDF link crosses"))
            }
        }
    }

    func testExpandedActionAndProfileVisibility() throws {
        let document = try compile(#"""
        \ifpdfprimitive\pdfstartlink\else\missing\fi
        \ifpdfprimitive\pdfendlink\else\missing\fi
        \def\style{/Border [0 0 1] /H /N /C[0 .5 1] /F 4}
        \def\action{goto name}\def\key{section*.3}
        \expandafter\let\expandafter\start\csname tex_pdfstartlink:D\endcsname
        \noindent A\start attr{\style}\action{\key} B\pdfendlink C\par
        \noindent\pdfdest name{\key}xyz\relax X
        """#)
        let link = try XCTUnwrap(document.pages.first?.pdfLinks?.first)
        XCTAssertEqual(link.target, "section*.3")
        XCTAssertEqual(link.appearance, .init(borderWidthBP: 1, highlight: "N", color: [0, 0.5, 1], flags: 4))
        XCTAssertNoThrow(try compile(#"\ifdefined\pdfstartlink\bad\fi\ifdefined\pdfendlink\bad\fi X"#, profile: .dvi))
    }

    func testReaderScalesEachEdgeAtFractionalMargins() throws {
        for percent in [80, 113, 200] {
            let reader = ReaderPageLayout(paperWidthMM: 148, paperHeightMM: 210,
                                          marginsMM: .init(top: 12.125, right: 13.375, bottom: 19.5, left: 14.875),
                                          textScalePercent: percent)
            let doc = try compile(#"\pdflinkmargin1pt\noindent "# + target + start +
                                  #"\vrule width8pt height10pt depth2pt"# + end + "A", reader: reader)
            let page = try XCTUnwrap(doc.pages.first)
            let rule = try XCTUnwrap(page.rules.first)
            let link = try XCTUnwrap(page.pdfLinks?.first)
            let pt = Double(65536 * percent) / 100
            XCTAssertEqual(Double(rule.xSP - link.leftSP), pt, accuracy: 1)
            XCTAssertEqual(Double(rule.ySP - link.topSP), pt, accuracy: 1)
            XCTAssertEqual(Double(link.rightSP - link.leftSP), 10 * pt, accuracy: 1)
            XCTAssertEqual(Double(link.bottomSP - link.topSP), 14 * pt, accuracy: 1)
        }
    }

    func testUnpairedMissingAndUnsupportedOperationsCannotDisappear() {
        for invalid in [
            start + "X", end + "Y", start + "X" + end,
            start + "A" + start + "B" + end + end + target,
            start + #"A\par\noindent B"# + end + target,
            #"\pdfstartlink user{/Subtype/Link}X\pdfendlink"#,
            #"\pdfstartlink goto name{pages}\relax X\pdfendlink"#,
            #"\pdfstartlink goto name{Hfootnote.1} newwindow X\pdfendlink"# + target,
            #"\pdfstartlink width2pt goto name{Hfootnote.1}\relax X\pdfendlink"# + target
        ] { XCTAssertThrowsError(try compile(#"\noindent "# + invalid), invalid) }
        XCTAssertThrowsError(try compile(start + "X" + end + target))
        for style in ["/Border[0 0 0 0]", "/C[0 0 2]", "/H/I/H/N", "/F 0", "/AA<<>>", "/A<<>>", "/C[0 0 1e0]"] {
            XCTAssertThrowsError(try compile(#"\noindent\pdfstartlink attr{"# + style +
                #"}goto name{Hfootnote.1}\relax X"# + end + target), style)
        }
    }
}
