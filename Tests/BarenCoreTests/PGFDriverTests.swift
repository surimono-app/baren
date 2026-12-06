import XCTest
@testable import BarenCore

final class PGFDriverTests: XCTestCase {
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private func document(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}\begin{document}\noindent "# + body + #"\end{document}"#])
    }
    private func draw(_ commands: String) -> String { #"\special{ps:: "# + commands + "}" }
    private let spInBP = 72.27 / 72 * 65536
    private func sp(_ bp: Double) -> Int64 { Int64((bp * spInBP).rounded()) }

    func testShippedPrologsAndCopiedBoxPaintAtEachUse() throws {
        let definition = #"\special{! /pgf1{gsave exec 2 pgfw 0 0 moveto 8 0 lineto pgfstr grestore} bind def}"#
        let picture = start + draw("{1 0 0 setrgbcolor} pgf1") + end
        let result = try document(#"\setbox0=\hbox{"# + picture + #"}X\copy0\kern12pt\copy0"# + definition + "Y")
        let page = try XCTUnwrap(result.pages.first)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.count, 2)
        XCTAssertEqual(paths.map(\.rgb), [0xff0000,0xff0000])
        XCTAssertEqual(paths.map(\.widthSP), [sp(2),sp(2)])
        let first = paths[0].segments, second = paths[1].segments
        XCTAssertEqual(first.map(\.kind), [.move,.line])
        XCTAssertEqual(first[1].pointsSP[0] - first[0].pointsSP[0], sp(8))
        XCTAssertEqual(second[0].pointsSP[0] - first[0].pointsSP[0], 12 * 65536)
        XCTAssertEqual(first[0].pointsSP[1], second[0].pointsSP[1])
        XCTAssertTrue(page.rules.isEmpty)
        XCTAssertEqual(page.paintOrder?.filter { $0.kind == "path" }.map(\.index), [0,1])
        let unused = try document(#"\setbox0=\hbox{"# + definition + "}X")
        XCTAssertNil(unused.pages[0].paths)
        XCTAssertThrowsError(try document(#"\setbox0=\hbox{"# + definition + "}X" + picture)) {
            XCTAssertTrue(String(describing: $0).contains("Undefined PGF object"))
        }
    }

    func testClippedTransformAndRestoredState() throws {
        let v = """
        save 5 8 0 0 pgfe eoclip newpath [1 0 0 1 4 2] concat
        1 0 0 setrgbcolor 0 0 moveto 2 4 3 5 6 8 curveto closepath pgfeofill
        restore 0 0 moveto 4 2 lineto pgfstr
        """
        let page = try XCTUnwrap(document("X" + start + draw(v) + end).pages.first)
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.evenOdd,.stroke])
        XCTAssertEqual(paths[0].rgb, 0xff0000)
        XCTAssertNil(paths[1].rgb)
        XCTAssertEqual(paths[0].clips.map(\.evenOdd), [true])
        XCTAssertTrue(paths[1].clips.isEmpty)
        let origin = paths[1].segments[0].pointsSP
        XCTAssertEqual(paths[0].segments[0].pointsSP,[origin[0]+sp(4), origin[1]-sp(2)])
        XCTAssertEqual(paths[0].segments[1].pointsSP,[origin[0]+sp(6),origin[1]-sp(6),origin[0]+sp(7),origin[1]-sp(7),origin[0]+sp(10),origin[1]-sp(10)])
        XCTAssertEqual(paths[0].clips[0].segments.map(\.kind), [.move,.line,.line,.line,.close])
    }

    func testReaderScalesCurvesClipsDashWidthsAndOriginsTogether() throws {
        let normal = ReaderPageLayout(paperWidthMM: 90, paperHeightMM: 120,
                                      marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10))
        let large = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
                                     marginsMM: .init(top: 20, right: 20, bottom: 20, left: 20), textScalePercent: 200)
        let drawing = start + draw("4 8 0 0 pgfe clip newpath [4 2] 1 setdash 2 pgfw 0 0 moveto 1 4 3 5 8 2 curveto pgfstr") + end
        let input = ["main.tex": #"\documentclass{baren}\begin{document}X"# + drawing + #"Y\end{document}"#]
        let pages = try [normal, large].map { try Baren.compile(entry: "main.tex", files: input, readerLayout: $0).pages[0] }
        let first = try XCTUnwrap(pages[0].paths?.first), second = try XCTUnwrap(pages[1].paths?.first)
        XCTAssertEqual(first.mapDimensions { $0 * 2 }, second)
        XCTAssertEqual(first.dashSP, [sp(4), sp(2)])
        XCTAssertEqual(first.clips.count, 1)
    }

    func testFutureletRecognizesImplicitOpenAndCloseBraces() throws {
        let body = #"\let\open=\bgroup\def\check{\ifx\look\open\else\errmessage{opening group not recognized}\fi}\futurelet\look\check{X}\def\stop{\ifx\look\egroup\else\errmessage{closing group not recognized}\fi}{\futurelet\look\stop}Y"#
        XCTAssertEqual(try document(body).pages[0].runs.map(\.text).joined(), "XY")
    }

    func testNullfontScopeCharacterWarningsAndFontDimensions() throws {
        let doc = try document(#"A{\nullfont\typeout{FACE=\fontname\font/\the\fontdimen6\nullfont/\the\tracinglostchars}\iffontchar\font65\errmessage{unexpected glyph}\fi LOST\char255\relax\tracinglostchars=0 N}\setbox0=\hbox{\nullfont\spaceskip=5pt\relax\space}\typeout{WD=\the\wd0}B"#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "AB")
        XCTAssertTrue(doc.messages.contains("FACE=nullfont/0.0pt/2"))
        XCTAssertTrue(doc.messages.contains("WD=5.0pt"))
        XCTAssertEqual(doc.messages.filter { $0.contains("Missing character") }.count, 5)
        XCTAssertThrowsError(try document(#"\nullfont\tracinglostchars=3 Q"#)) {
            XCTAssertTrue(String(describing: $0).contains("Missing character U+51"))
        }
    }

    func testDVIColorsExecuteInOrderWithPGFSetrgbcolor() throws {
        let line = draw("0 0 moveto 1 0 lineto pgfstr")
        let picture = start + #"\special{color push Red}"# + line + draw("0 1 0 setrgbcolor") + line
            + #"\special{color push Red}"# + line + #"\special{color pop}"# + line + #"\special{color pop}"# + line + end
        let page = try XCTUnwrap(document("X" + picture).pages.first)
        XCTAssertEqual(page.paths?.map(\.rgb), [0xff0000, 0x00ff00, 0xff0000, 0xff0000, nil])
        XCTAssertTrue(page.paintOrder?.allSatisfy { ["rule", "run", "path"].contains($0.kind) } == true)
    }

    func testColorProceduresSurviveGrestoreUntilVMRestore() throws {
        let command = """
        save gsave /pgfsc{1 0 0 setrgbcolor}def grestore
        pgfsc 0 0 moveto 1 0 lineto pgfstr restore
        pgfsc 1 0 moveto 2 0 lineto pgfstr
        """
        let paths = try XCTUnwrap(document("X" + start + draw(command) + end).pages[0].paths)
        XCTAssertEqual(paths.map(\.rgb), [0xff0000, nil])
    }

    func testUnimplementedOperationsAndUnbalancedProgramsAreDiagnosed() {
        for (body, expectation) in [
            (start + draw("unknownDrawingOperator") + end,"Unsupported PGF"),
            (start + draw("grestore") + end,"Mismatched PGF"),
            (start + draw("save") + end,"Unbalanced PGF"),
            (start + draw("1 2 lineto") + end,"current point"),
            (start + draw("[2 0 0 1 0 0] concat 0 0 moveto 1 1 lineto pgfstr") + end,"Nonuniform"),
            (start + draw("save grestore") + end,"Mismatched"),
            (start + draw("{} pgf2") + end, "Undefined PGF object"),
            (#"\special{! /pgf2{gsave exec unknownDrawingOperator grestore} bind def}"#, "Unsupported PGF"),
            (start + draw("0 0 moveto") + #"\special{ps::[end]}"#, "Unbalanced PGF")
        ] {
            XCTAssertThrowsError(try document("X" + body)) { XCTAssertTrue(String(describing: $0).contains(expectation), String(describing: $0)) }
        }
    }
}
