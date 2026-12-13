import XCTest
@testable import BarenCore

final class PGFNestedPictureTests: XCTestCase {
    private let start = #"\special{ps: }\special{ps::[begin]}\special{ps:: pgfo}"#
    private let suspend = #"\special{ps:: pgfs}\special{ps::[end]}"#
    private let resume = #"\special{ps::[begin]}\special{ps:: pgfr}"#
    private let end = #"\special{ps:: pgfc}\special{ps::[end]}"#
    private func draw(_ body: String) -> String { #"\special{ps:: "# + body + "}" }
    private func sp(_ bp: Double) -> Int64 { Int64((bp * (72.27 / 72 * 65536)).rounded()) }
    private func compile(_ body: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}\begin{document}\noindent "#
                + body + #"\end{document}"#], fontProfile: .computerModern,
            engineProfile: .dvi, readerLayout: reader)
    }
    private func picture(_ text: String, commands: String = "") -> String {
        start + draw(commands + " 0 0 moveto 8 0 lineto pgfstr") + suspend + text
            + resume + draw("0 2 moveto 8 2 lineto pgfstr") + end
    }

    func testNestedTranslationsAccumulateAndRestoreAtEachPictureEnd() throws {
        func body(_ outer: String, _ inner: String) -> String {
            #"\special{color rgb 0 1 0}A"# + picture("B"
                + picture("C", commands: inner + " 0 0 1 setrgbcolor") + "D",
                commands: outer + " 1 0 0 setrgbcolor") + "E"
        }
        let base = try compile(body("", "")).pages[0]
        let moved = try compile(body("12 8 translate", "3 4 translate")).pages[0]
        XCTAssertEqual(moved.runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(moved.runs.map(\.fillRGB), [0x00ff00, 0xff0000, 0x0000ff, 0xff0000, 0x00ff00])
        for (index, offset) in [(0, (0.0, 0.0)), (1, (12.0, 8.0)), (2, (15.0, 12.0)), (3, (12.0, 8.0)), (4, (0.0, 0.0))] {
            XCTAssertEqual(moved.runs[index].xSP, base.runs[index].xSP + sp(offset.0))
            XCTAssertEqual(moved.runs[index].ySP, base.runs[index].ySP - sp(offset.1))
        }
        let paths = try XCTUnwrap(moved.paths)
        XCTAssertEqual(paths.map(\.rgb), [0xff0000, 0x0000ff, 0x0000ff, 0xff0000])
        XCTAssertEqual(paths[0].segments[0].pointsSP, [moved.runs[1].xSP, moved.runs[1].ySP])
        XCTAssertEqual(paths[1].segments[0].pointsSP, [moved.runs[2].xSP, moved.runs[2].ySP])
        XCTAssertEqual(moved.paintOrder?.map(\.kind), ["run", "path", "run", "path", "run", "path", "run", "path", "run"])
    }

    func testNestedBeginSelectsBlackAndInheritsLineWidth() throws {
        let page = try compile(#"\special{color rgb 0 1 0}A"# + picture("B"
            + picture("C") + "D", commands: "12 8 translate 1 0 0 setrgbcolor 2 pgfw") + "E").pages[0]
        XCTAssertEqual(page.runs.map(\.fillRGB), [0x00ff00, 0xff0000, 0, 0xff0000, 0x00ff00])
        XCTAssertEqual(page.paths?.map(\.rgb), [0xff0000, 0, 0, 0xff0000])
        XCTAssertEqual(page.paths?.map(\.widthSP), Array(repeating: sp(2), count: 4))
    }

    func testNestedLogicalColorSurvivesGraphicsRestoresAtNextPage() throws {
        let child = picture(#"\special{color push rgb 0 0 1}C"#, commands: "1 0 1 setrgbcolor")
        let result = try compile(#"\special{color rgb 0 1 0}A"#
            + picture("B" + child + "D", commands: "1 0 0 setrgbcolor")
            + #"E\newpage F\special{color pop}G"#)
        XCTAssertEqual(result.pages[0].runs.map(\.fillRGB), [0x00ff00, 0xff0000, 0x0000ff, 0xff0000, 0x00ff00])
        XCTAssertEqual(result.pages[0].paths?.map(\.rgb), [0xff0000, 0xff00ff, 0xff00ff, 0xff0000])
        XCTAssertEqual(result.pages[1].runs.map(\.fillRGB), [0x0000ff, 0x00ff00])
    }

    func testTwoNestedLevelsRestoreTheirOwnTranslationAndPhysicalInk() throws {
        func body(_ shifted: Bool) -> String {
            let third = picture("D", commands: (shifted ? "-2 1 translate " : "") + "0 1 0 setrgbcolor")
            let second = picture("C" + third + "E", commands: (shifted ? "3 4 translate " : "") + "0 0 1 setrgbcolor")
            return "A" + picture("B" + second + "F", commands: (shifted ? "12 8 translate " : "") + "1 0 0 setrgbcolor") + "G"
        }
        let base = try compile(body(false)).pages[0], moved = try compile(body(true)).pages[0]
        XCTAssertEqual(moved.runs.map(\.fillRGB), [nil, 0xff0000, 0x0000ff, 0x00ff00, 0x0000ff, 0xff0000, nil])
        let offsets: [(Double, Double)] = [(0,0), (12,8), (15,12), (13,13), (15,12), (12,8), (0,0)]
        for (i, offset) in offsets.enumerated() {
            XCTAssertEqual(moved.runs[i].xSP, base.runs[i].xSP + sp(offset.0))
            XCTAssertEqual(moved.runs[i].ySP, base.runs[i].ySP - sp(offset.1))
        }
        XCTAssertEqual(moved.paths?.map(\.rgb), [0xff0000, 0x0000ff, 0x00ff00, 0x00ff00, 0x0000ff, 0xff0000])
    }

    func testCopiedAndDiscardedNestedBoxesKeepPhysicalShipoutOrder() throws {
        let nested = picture("B" + picture("C", commands: "3 4 translate 0 0 1 setrgbcolor") + "D",
                             commands: "12 8 translate 1 0 0 setrgbcolor")
        let page = try compile(#"\setbox0=\hbox{"# + nested + #"}\copy0\kern12pt\box0 E"#).pages[0]
        XCTAssertEqual(page.runs.map(\.text), ["B", "C", "D", "B", "C", "D", "E"])
        XCTAssertEqual(page.runs.map(\.fillRGB), [0xff0000, 0x0000ff, 0xff0000, 0xff0000, 0x0000ff, 0xff0000, nil])
        XCTAssertEqual(page.paths?.count, 8)
        let discarded = try compile(#"\setbox0=\hbox{"# + start + suspend + start + #"X}A"#)
        XCTAssertEqual(discarded.pages[0].runs.map(\.text), ["A"])
        XCTAssertNil(discarded.pages[0].paths)
    }

    func testNestedPicturesRequireBalancedSuspendedTextAndStayOnOnePage() throws {
        for (body, reason) in [
            (start + start + end + end, "Unexpected PGF origin"),
            (start + suspend + #"\special{ps: }A"#, "incomplete nested"),
            (start + suspend + #"\special{ps: }\special{ps::[begin]}\special{ps::[end]}"#, "Unbalanced PGF section"),
            (start + suspend + start + draw("pgfc") + "A", "incomplete nested"),
            (start + suspend + start + draw("pgfc pgfo") + end + "A" + resume + end, "before reopening"),
            (start + suspend + picture("A") + #"\newpage B"# + resume + end, "Unclosed PGF picture"),
            (start + draw("[2 0 0 2 0 0] concat") + suspend + picture("A") + resume + end, "translation or an exact quarter turn"),
            (start + draw("[0 1 -1 0 0 0] concat") + suspend + picture("A") + resume + end, "Nested PGF pictures in rotated"),
            (start + draw("0 0 moveto 1 1 lineto") + suspend + picture("A") + resume + end, "empty suspended path")
        ] {
            XCTAssertThrowsError(try compile(body), body) {
                XCTAssertTrue(String(describing: $0).contains(reason), String(describing: $0))
            }
        }
        let tooDeep = String(repeating: start + suspend, count: 66)
        XCTAssertThrowsError(try compile(tooDeep + "A")) {
            XCTAssertTrue(String(describing: $0).contains("picture nesting limit"), String(describing: $0))
        }
    }

    func testNestedResolvedStateSurvivesReaderScalingAndJSON() throws {
        let normal = ReaderPageLayout(paperWidthMM: 90, paperHeightMM: 120,
            marginsMM: .init(top: 10, right: 10, bottom: 10, left: 10))
        let large = ReaderPageLayout(paperWidthMM: 180, paperHeightMM: 240,
            marginsMM: .init(top: 20, right: 20, bottom: 20, left: 20), textScalePercent: 200)
        let body = "A" + picture("B" + picture("C", commands: "3 4 translate 0 0 1 setrgbcolor") + "D",
                                 commands: "12 8 translate 1 0 0 setrgbcolor") + "E"
        let first = try compile(body, reader: normal).pages[0], second = try compile(body, reader: large)
        XCTAssertEqual(second.pages[0].runs.map(\.xSP), first.runs.map { $0.xSP * 2 })
        XCTAssertEqual(second.pages[0].runs.map(\.ySP), first.runs.map { $0.ySP * 2 })
        XCTAssertEqual(second.pages[0].paths, first.paths?.map { $0.mapDimensions { $0 * 2 } })
        XCTAssertEqual(second.pages[0].paintOrder, first.paintOrder)
        let decoded = try JSONDecoder().decode(PageDocument.self, from: JSONEncoder().encode(second))
        XCTAssertEqual(decoded.pages[0].paths, second.pages[0].paths)
    }
}
