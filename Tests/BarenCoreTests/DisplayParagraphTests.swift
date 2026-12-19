import BarenParagraph
import XCTest
@testable import BarenCore

final class DisplayParagraphTests: XCTestCase {
    private let skips = DisplaySkips(above: TeXGlue(widthSP: 8), below: TeXGlue(widthSP: 9),
                                     aboveShort: TeXGlue(widthSP: 3), belowShort: TeXGlue(widthSP: 4))
    private let line = LineMeasure(indentSP: 0, widthSP: 64)
    private let interline = InterlineSpacing(leading: 13, lineSkip: 2, limit: 0)

    private func row(left: Bool? = nil) throws -> DisplayMathRow {
        let formula = MathBox(widthSP: 20, ascentSP: 8, descentSP: 2, runs: [])
        let number = left.map { DisplayMathRow.Number(box: formula, left: $0, symbolQuad: 25) }
        return try DisplayMathRow(formula: formula, measure: 64, number: number, usesDisplaySkips: true)
    }

    func testAdjustedTextUsesItsLastVisibleNodeForDisplaySpacing() throws {
        // latex and pdflatex, 10pt article. A final kern or the right
        // margin does not extend the visible part of the preceding line.
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for (measure, before, short) in [
            (60, "A.", false), (68, "A.", true), (76, "A A", false), (96, "A A", true),
            (76, #"A.\kern16pt"#, true), (96, #"A\hbox{b}\kern15pt"#, true),
            (96, #"A\hbox to24pt{b\hfil}"#, false),
            (126, #"\leftskip=0pt plus1fil A."#, false),
            (126, #"\rightskip=0pt plus1fil A."#, true)
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \lpcode\font65=100 \rpcode\font46=350 \rpcode\font65=150
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \hsize=\#(measure)pt
            \abovedisplayskip=16pt \abovedisplayshortskip=2pt
            \belowdisplayskip=13pt \belowdisplayshortskip=5pt
            \noindent \#(before)$$x$$\pdfprotrudechars=0 \pdfadjustspacing=0 B\par
            \end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = try XCTUnwrap(doc.pages.first).runs
                let origin = try XCTUnwrap(runs.first).ySP
                XCTAssertEqual(runs.suffix(2).map(\.text), ["x", "B"])
                XCTAssertEqual(runs.suffix(2).map { $0.ySP - origin },
                               short ? [917_504, 2_031_616] : [1_835_008, 3_473_408], "\(measure)pt \(before)")
            }
        }
    }

    func testShortSkipRequiresClearanceBeyondTheTwoQuads() throws {
        let paragraph = DisplayParagraph(horizontal: true, width: 12, line: line, textQuad: 5)
        let formula = try row()
        XCTAssertEqual(formula.formulaOffset, 22)
        for indent: Int64 in [-1, 0, 1] {
            let spacing = paragraph.spacing(for: formula, skips: skips, displayIndent: indent,
                                             paragraphIndent: 6, bracketWidth: nil)
            XCTAssertEqual(spacing.above, indent > 0 ? skips.aboveShort : skips.above)
            XCTAssertEqual(spacing.below, indent > 0 ? skips.belowShort : skips.below)
        }
    }

    func testImplicitParagraphAddsIndentToTheBracketWidthBeforeComparing() throws {
        let paragraph = DisplayParagraph(horizontal: false, width: nil, line: line, textQuad: 5)
        let formula = try row()
        for bracket: Int64? in [nil, 7] {
            // The leading edge is 22. The normal skip still applies
            // at exactly the paragraph width plus two 5sp quads.
            let indent = 12 - (bracket ?? 0)
            for delta: Int64 in [-1, 0, 1] {
                let spacing = paragraph.spacing(for: formula, skips: skips, displayIndent: delta,
                                                paragraphIndent: indent, bracketWidth: bracket)
                XCTAssertEqual(spacing.above, delta > 0 ? skips.aboveShort : skips.above)
                XCTAssertEqual(spacing.below, delta > 0 ? skips.belowShort : skips.below)
            }
        }
    }

    func testSeparateNumbersSuppressOnlyTheirOwnSkip() throws {
        let paragraph = DisplayParagraph(horizontal: true, width: nil, line: line, textQuad: 5)
        let left = paragraph.spacing(for: try row(left: true), skips: skips, displayIndent: 0,
                                     paragraphIndent: 0, bracketWidth: nil)
        XCTAssertNil(left.above)
        XCTAssertEqual(left.below, skips.below)
        let right = paragraph.spacing(for: try row(left: false), skips: skips, displayIndent: 0,
                                      paragraphIndent: 0, bracketWidth: nil)
        XCTAssertEqual(right.above, skips.aboveShort)
        XCTAssertNil(right.below)
        let zero = paragraph.spacing(for: try row(), skips: DisplaySkips(), displayIndent: 0,
                                     paragraphIndent: 0, bracketWidth: nil)
        XCTAssertEqual(zero.above, TeXGlue())
        XCTAssertEqual(zero.below, TeXGlue())
    }

    func testFirstBaselineDistinguishesEmptyListIndentAndBracket() throws {
        var position = ColumnBodyPosition()
        position.previousLine = (40, 3, 6)
        func baseline(_ horizontal: Bool, width: Int64? = nil, bracket: Int64? = nil) throws -> Int64 {
            let paragraph = DisplayParagraph(horizontal: horizontal, width: width, line: line, textQuad: 5)
            let spacing = paragraph.spacing(for: try row(), skips: skips, displayIndent: 0,
                                            paragraphIndent: 0, bracketWidth: bracket)
            return spacing.baseline(height: 8, firstBaseline: 10, position: position, interline: interline)
        }
        XCTAssertEqual(try baseline(true, width: 12), 40 + 8 + 13)
        XCTAssertEqual(try baseline(true), 40 + 6 + 3 + 13)
        XCTAssertEqual(try baseline(false), 40 + 6 + 13 + 3 + 13)
        XCTAssertEqual(try baseline(false, bracket: 30), 40 + 6 + 3 + 8 + 13)
        position.previousLine = nil
        position.y = 47
        XCTAssertEqual(try baseline(true, width: 12), 10)
        XCTAssertEqual(try baseline(true), 10)
        XCTAssertEqual(try baseline(false), 47 + 3 + 13)
    }
}
