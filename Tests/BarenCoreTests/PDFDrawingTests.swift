import XCTest
@testable import BarenCore

final class PDFDrawingTests: XCTestCase {
    private func compile(_ body: String, profile: BarenEngineProfile = .pdfTeX) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "# + body + "\n" + #"\end{document}"#],
            fontProfile: .computerModern, engineProfile: profile)
    }

    private func scaled(_ bp: Double) -> Int64 {
        Int64((bp * (72.27 / 72 * 65536)).rounded())
    }

    func testPDFPaintOrderStrokeFillAndClip() throws {
        let doc = try compile(#"""
        \pdfliteral{q 0 0 20 12 re W*}\pdfliteral{n}%
        \pdfliteral{0.1 0.2 0.3 rg 0 0 .25 0 K [.5 2] .25 d 1 J 2 j 9 M 1.5 w}%
        \def\rect{1 2 4 6 re B*}\pdfliteral{\rect\space Q}%
        """#)
        let page = doc.pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.evenOdd, .stroke])
        XCTAssertEqual(paths[0].segments, paths[1].segments)
        XCTAssertEqual(paths[0].rgbComponents, try RGBComponents(red: 0.1, green: 0.2, blue: 0.3))
        XCTAssertEqual(paths[1].rgbComponents, try RGBComponents(red: 1, green: 1, blue: 0.75))
        XCTAssertEqual(paths[0].clips.count, 1)
        XCTAssertEqual(paths[0].clips, paths[1].clips)
        XCTAssertTrue(paths[0].clips[0].evenOdd)
        XCTAssertEqual(paths[0].segments.map(\.kind), [.move, .line, .line, .line, .close])
        let origin = paths[0].clips[0].segments[0].pointsSP
        XCTAssertEqual(paths[0].segments[2].pointsSP, [origin[0] + scaled(5), origin[1] - scaled(8)])
        XCTAssertEqual(paths[1].lineCap, 1)
        XCTAssertEqual(paths[1].lineJoin, 2)
        XCTAssertEqual(paths[1].miterLimit, 9)
        XCTAssertEqual(paths[1].widthSP, scaled(1.5))
        XCTAssertEqual(paths[1].dashSP, [scaled(0.5), scaled(2)])
        XCTAssertEqual(paths[1].dashPhaseSP, scaled(0.25))
        XCTAssertEqual(page.paintOrder?.filter { $0.kind == "path" }.map(\.index), [0, 1])
        XCTAssertFalse(try doc.classicDVI().isEmpty)
    }

    func testPGFArrowAndBalancedTextAtDifferentOrigin() throws {
        let page = try compile(#"""
        \pdfliteral{q 0 G 0 g .3985 w q 0 1 -1 0 2 5 cm}%
        \pdfliteral{q .31879 w [ ] 0 d 1 J 1 j -1 1 m -1 .9 0 .1 .3 0 c 0 -.1 -1 -.9 -1 -1 c S Q Q}%
        \setbox0=\hbox{\pdfliteral{q .25 g 1 0 0 1 1 3 cm}\rlap{X}\pdfliteral{Q}}%
        \rlap{\kern5pt\copy0}\pdfliteral{n Q}Y%
        """#).pages[0]
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertEqual(path.segments.map(\.kind), [.move, .curve, .curve])
        XCTAssertEqual(path.widthSP, scaled(0.31879))
        XCTAssertEqual(page.runs.map(\.text), ["X", "Y"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0x404040, nil])
        XCTAssertEqual(page.runs[0].xSP - page.runs[1].xSP, 5 * 65536 + scaled(1))
        XCTAssertEqual(page.runs[0].ySP - page.runs[1].ySP, -scaled(3))
    }

    func testGraphicsInkIsRestoredForRulesAndTheLogicalColorStackSurvives() throws {
        let page = try compile(#"""
        \setbox0=\hbox{\vrule width1pt height3pt}\wd0=0pt
        \pdfliteral{q .2 g}\copy0\pdfcolorstack0 push{.5 g .5 G}\copy0\pdfliteral{Q}\copy0%
        \pdfcolorstack0 pop\copy0%
        \pdfsave\pdfcolorstack0 push{.75 g .75 G}\copy0\pdfrestore\copy0\pdfcolorstack0 pop
        """#).pages[0]
        XCTAssertEqual(page.rules.map(\.fillRGB), [0x333333, 0x808080, nil, nil, 0xbfbfbf, nil])
    }

    func testDiscardedGraphicsAndCopiesOnlyPaintAtShipout() throws {
        let page = try compile(#"""
        \setbox1=\hbox{\pdfliteral{q .5 g 1 1 4 1 re f}}%
        \setbox0=\hbox{\pdfliteral{q 0 0 m 2 0 l S Q}}%
        \copy0\kern6pt\copy0%
        """#).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.stroke, .stroke])
        XCTAssertEqual(paths[1].segments[0].pointsSP[0] - paths[0].segments[0].pointsSP[0], 6 * 65536)
    }

    func testUnsupportedContentAndMalformedOperandsAreNotDrawn() throws {
        let point = SourcePoint(file: "literal", line: 1, column: 1)
        for text in ["", "q /F1 12 Tf Q", "BT (text) Tj ET", "/I Do", "/X gs", "BI", "q %comment",
                     "q 1e2 w Q", "q 0x1 w Q", "q . w Q", "q .0000000000001 w Q", "q 1.0000000001 g Q",
                     "q 2 g Q", "q 0 w Q", "q .2 J Q", "q 3 j Q", "q -1 M Q", "q 1 2 m 3 Q",
                     "q [1 -1] 0 d Q", "q [0 0] 1 d Q", "q [] [] 0 d Q", "q [-] 1 d Q",
                     "q [1 2] 0 w Q", "q 1 d Q", "q 1 0 0 0 0 0 cm Q", "q 1 2", "q [1 2]"] {
            XCTAssertThrowsError(try PDFDrawing.parse(text, at: point), text)
        }
    }

    func testRejectUnbalancedOrUnrepresentableDrawingState() {
        for value in ["Q", "q", "q 1 2 l S Q", "q 1 2 m Q", "q 0 1 m 1 w Q",
                      "q 1 2 m W Q", "q 0 0 3 4 re W S Q", "q W n Q",
                      "q 1 0 .2 1 0 0 cm 0 0 m 1 1 l S Q", String(repeating: "q ", count: 65)] {
            XCTAssertThrowsError(try compile(#"\pdfliteral{"# + value + "}X"), value)
        }
        for body in [#"\pdfliteral{q}\kern1pt\pdfliteral{Q}"#,
                     #"\pdfliteral{q}\pdfsave\pdfrestore\pdfliteral{Q}"#,
                     #"\pdfliteral{q 0 1 -1 0 0 0 cm}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral{q 0 0 1 1 re W n}\rlap{X}\pdfliteral{Q}"#,
                     #"\pdfliteral direct{q Q}"#, #"\pdfliteral page{q Q}"#] {
            XCTAssertThrowsError(try compile(body), body)
        }
        XCTAssertThrowsError(try compile(#"\pdfliteral{q Q}"#, profile: .dvi))
    }
}
