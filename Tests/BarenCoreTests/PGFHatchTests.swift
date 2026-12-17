import Foundation
import XCTest
@testable import BarenCore

final class PGFHatchTests: XCTestCase {
    private let cell = "ps: save true setglobal globaldict begin /pgfpat31 { [/Pattern /DeviceRGB] setcolorspace gsave initgraphics << /Type /Pattern /PatternType 1 /PaintType 2 /TilingType 1 /BBox [-1 -1 4 4] /XStep 3 /YStep 3 /Matrix [1 0 0 1 0 0] /PaintProc { begin 2 dict begin save .4 pgfw 0 0 moveto 3.1 3.1 lineto pgfstr restore end end } bind >> matrix makepattern grestore setcolor } bind def end restore"
    private var mark: String { #"\special{"# + cell + "}" }
    private func layer(_ contents: String, name: String = "background") -> String {
        "\\AddToHook{shipout/" + name + "}{" + contents + "}"
    }
    private func draw(_ body: String = "gsave pgffc pgffill grestore newpath", definition: String = "1 .2 0 pgfpat31") -> String {
        #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
            + #"\special{ps:: /pgffc{"# + definition + #"}def}"#
            + #"\special{ps:: 0 0 moveto 17 0 lineto 17 8 lineto closepath}"#
            + #"\special{ps:: "# + body + #"}\special{ps:: pgfc}\special{ps::[end]}"#
    }
    private func compile(_ declarations: String, _ body: String, _ engine: BarenEngineProfile = .dvi) throws -> PageDocument {
        let source = #"\documentclass{baren}"# + declarations
            + #"\pagestyle{empty}\begin{document}\noindent "# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    func testRepeatedCellKeepsItsFirstPageAndOnlyNewDefinitionsConsumeTheLimit() throws {
        var output = DVIOutputState()
        func parse(_ declaration: String) throws -> HatchPattern {
            let point = SourcePoint(file: "main.tex", line: 1, column: 1)
            guard case let .hatchDeclaration(_, pattern)? = try PGFSpecial.layerDeclaration(declaration, at: point)?.body
            else { throw BarenError("Expected a hatch declaration") }
            return pattern
        }
        let pattern = try parse(cell)
        for id in 1...256 { try output.registerHatch(id, cell: pattern, page: 2) }
        try output.registerHatch(31, cell: pattern, page: 9)
        XCTAssertEqual(output.hatches[31]?.firstPage, 2)
        let other = try parse(cell.replacingOccurrences(of: "/YStep 3", with: "/YStep 4"))
        XCTAssertThrowsError(try output.registerHatch(31, cell: other, page: 9)) {
            XCTAssertEqual(String(describing: $0), "Conflicting PGF hatch definitions")
        }
        XCTAssertThrowsError(try output.registerHatch(257, cell: pattern, page: 9)) {
            XCTAssertEqual(String(describing: $0), "PGF hatch definition limit exceeded")
        }
        XCTAssertEqual(output.hatches[31]?.cell, pattern)
        XCTAssertNil(output.hatches[257])
    }

    func testConflictingHatchReportsTheDeclarationOnTheSecondPage() {
        let changed = mark.replacingOccurrences(of: "/YStep 3", with: "/YStep 4")
        let source = [#"\documentclass{baren}\pagestyle{empty}"#, layer(mark), #"\begin{document}A\newpage"#,
                      layer(changed), #"B\end{document}"#].joined(separator: "\n")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                               fontProfile: .computerModern, engineProfile: .dvi)) { error in
            let diagnostic = error as? EngineDiagnostic
            XCTAssertEqual(diagnostic?.reason, "Conflicting PGF hatch definitions")
            XCTAssertEqual(diagnostic?.point, SourcePoint(file: "main.tex", line: 4, column: 32))
        }
    }

    func testClippedStrokesKeepTheSheetOriginAndInkOrder() throws {
        let doc = try compile(layer(mark), "A" + draw() + "B")
        let page = doc.pages[0]
        let path = try XCTUnwrap(page.paths?.first)
        XCTAssertTrue(page.pendingHatches.isEmpty)
        XCTAssertEqual(page.paintOrder?.map(\.kind), ["run","path","run"])
        XCTAssertEqual(path.style, .stroke)
        XCTAssertEqual(path.clips.count, 1)
        XCTAssertFalse(path.clips[0].evenOdd)
        XCTAssertEqual(path.clips[0].segments.map(\.kind), [.move,.line,.line,.close])
        XCTAssertEqual(path.rgb, 0xff3300)
        XCTAssertEqual(path.widthSP, 26313)
        XCTAssertGreaterThan(path.segments.count, 12)
        let height = page.mediaHeightSP ?? page.heightSP
        let step = 3.0 * 72.27 / 72 * 65536
        for i in stride(from: 0, to: path.segments.count, by: 2) {
            XCTAssertEqual(path.segments[i].kind, .move)
            XCTAssertEqual(path.segments[i+1].kind, .line)
            let values = path.segments[i].pointsSP
            for position in [values[0], height - values[1]] {
                XCTAssertEqual(Int64(((Double(position) / step).rounded() * step).rounded()), position)
            }
        }
        let dvi = String(decoding: try doc.classicDVI(), as: UTF8.self)
        XCTAssertTrue(dvi.contains("clip newpath"))
        XCTAssertFalse(dvi.contains("makepattern"))
        XCTAssertFalse(try Baren.html(doc).contains("pgfpat31"))
    }

    func testOnlyShippedBackgroundDeclarationsAreUsable() throws {
        let page = try compile(layer(mark + mark), "A" + draw() + #"\newpage B"# + draw("gsave pgffc pgfeofill grestore newpath"))
        XCTAssertEqual(page.pages.count, 2)
        XCTAssertEqual(page.pages.last?.paths?.first?.clips.last?.evenOdd, true)
        XCTAssertThrowsError(try compile("", "A" + draw()))
        XCTAssertThrowsError(try compile(layer(#"\setbox0=\hbox{"# + mark + "}"), "A" + draw()))
        XCTAssertThrowsError(try compile(layer(mark, name: "foreground"), "A" + draw()))
        let conflict = mark.replacingOccurrences(of: "/YStep 3", with: "/YStep 2")
        XCTAssertThrowsError(try compile(layer(mark + conflict), "A" + draw()))
    }

    func testPageNumberResetsDoNotMoveTheFirstPatternDeclaration() throws {
        let later = #"\newpage\setcounter{page}{1}"# + layer(mark)
        let after = try compile("", "A" + later + "B" + draw())
        XCTAssertEqual(after.pages.count, 2)
        XCTAssertEqual(after.pages[1].paths?.first?.clips.count, 1)
        XCTAssertThrowsError(try compile("", "A" + draw() + later + "B")) { error in
            XCTAssertTrue(String(describing: error).contains("Missing PGF hatch declaration"))
        }
    }

    func testPositionUsesTheSelectedSheetAndNotTheShiftedPicture() throws {
        let spaced = mark.replacingOccurrences(of: "/XStep 3 /YStep 3", with: "/XStep 5 /YStep 7")
        let config = layer(spaced) + #"\hoffset=3pt\voffset=5pt"#
        for stock in ["", #"\special{papersize=510pt,721pt}"#] {
            let engine: BarenEngineProfile = stock.isEmpty ? .standard : .dvi
            let page = try compile(config, stock + "A" + draw(), engine).pages[0]
            let height = page.mediaHeightSP ?? page.heightSP
            if !stock.isEmpty { XCTAssertEqual(height, 721 * 65536) }
            let hatch = try XCTUnwrap(page.paths?.first)
            let sp = 72.27 / 72 * 65536
            for point in hatch.segments where point.kind == .move {
                for (n, step) in [(point.pointsSP[0], 5.0 * sp), (height - point.pointsSP[1], 7.0 * sp)] {
                    XCTAssertEqual(n, Int64(((Double(n) / step).rounded() * step).rounded()))
                }
            }
        }
    }

    func testDictionaryRestoreAndSolidPaintRegistration() throws {
        let fill = "gsave pgffc pgffill grestore newpath"
        let solid = "/pgffc{0 0 1 setrgbcolor}def"
        let body = "A" + draw("gsave " + solid + " grestore " + fill)
            + draw("save " + solid + " restore " + fill) + draw("/pgffc{}def " + fill) + draw()
        let page = try compile(layer(mark), body).pages[0]
        let paths = try XCTUnwrap(page.paths)
        XCTAssertEqual(paths.map(\.style), [.fill, .stroke, .fill, .stroke])
        XCTAssertEqual(paths.map(\.clips.count), [0, 1, 0, 1])
        XCTAssertEqual(paths[0].rgb, 0x0000ff)
        XCTAssertEqual(paths[1].rgb, 0xff3300)
    }

    func testExtremeWorkAndCoordinatesAreBounded() throws {
        for size in ["0.001", "0.06"] {
            let dense = mark.replacingOccurrences(of: "Step 3", with: "Step " + size)
            XCTAssertThrowsError(try compile(layer(dense), "A" + draw())) { error in
                XCTAssertTrue(String(describing: error).contains("limit exceeded"))
            }
        }
    }

    func testInvalidCellsAndUnrepresentableUsesStop() throws {
        for (token, replacement) in [("/PaintType 2", "/PaintType 1"), ("/YStep 3", "/YStep -1"),
                                      ("/XStep 3", "/XStep 0.001"), ("pgfstr", "pgffill"),
                                      ("3.1 3.1", "9 9"), ("1 0 0 1", "1 1 0 1"),
                                      ("pgfw", "pgfw 1 0 0 setrgbcolor"), ("bind def", "bind def quit")] {
            let bad = mark.replacingOccurrences(of: token, with: replacement)
            XCTAssertThrowsError(try compile(layer(bad), "A" + draw()), token)
        }
        for op in ["pgffc pgffill", "gsave pgffc pgfstr grestore", "gsave pgffc pgffill pgfstr grestore"] {
            XCTAssertThrowsError(try compile(layer(mark), "A" + draw(op)), op)
        }
        for ink in ["pgfpat31", "1 1 2 pgfpat31", "1 0 0 pgfpat031", "1 0 0 pgfpat32"] {
            XCTAssertThrowsError(try compile(layer(mark), "A" + draw(definition: ink)), ink)
        }
    }
}
