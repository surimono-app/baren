import BarenParagraph
import XCTest
@testable import BarenCore

final class PhysicalPageMaterialTests: XCTestCase {
    private let source = SourcePoint(file: "columns.tex", line: 1, column: 1)

    private func tokens(_ name: String) -> [TeXToken] {
        name.isEmpty ? [] : [TeXToken(symbol: .control(name), point: source)]
    }

    private func mark(_ name: String, _ number: Int = 0) -> ColumnMark {
        .tex(TeXPageMark(number: number, tokens: tokens(name)))
    }

    private func page(_ x: Int64, _ y: Int64, id: Int? = nil) -> BarenPage {
        var page = BarenPage(widthSP: 200, heightSP: 300)
        page.rules = [PageRule(xSP: x, ySP: y, widthSP: 1, heightSP: 1)]
        if let id {
            page.rules.append(PageRule(xSP: x + 1, ySP: y + 2, widthSP: 0, heightSP: 0, deferredIO: id))
        }
        return page
    }

    private func frame(_ rule: Int64 = 2, height: Int64 = 150) -> TwoColumnPageFrame {
        TwoColumnPageFrame(paperWidth: 200, paperHeight: 300, left: 9, originY: 14,
                           textWidth: 107, columnWidth: 50, columnHeight: height, ruleWidth: rule)
    }

    func testHeadingPrecedesBothColumnsAndCoordinatesFollowEachCopyOfAWrite() throws {
        let left = PageOutputMaterial(writes: [7, 4], marks: [mark("L")], outputMarks: TeXMarkSnapshot())
        var first = HeldPageColumn(page: page(10, 19, id: 7), material: left, hasFloatingMaterial: false)
        var second = page(11, 20, id: 7)
        let top = FullWidthPageTop(page: page(2, 3, id: 7), height: 25, writes: [7], marks: [mark("H")])
        var output = PageOutputMaterial(writes: [7], marks: [mark("R")], outputMarks: TeXMarkSnapshot())
        first.complete(with: &second, output: &output, frame: frame(), top: top)
        XCTAssertEqual(output.writes, [7, 7, 4, 7])
        let markNames = output.marks.compactMap { item -> String? in
            guard case .tex(let mark) = item else { return nil }
            return mark.tokens.first?.symbol.name
        }
        XCTAssertEqual(markNames, ["H", "L", "R"])
        let operations = try second.takeShippedOperations(output.writes, pageNumber: 13, marks: output.outputMarks)
        XCTAssertEqual(operations.map(\.page), [13, 13, 13, 13])
        XCTAssertEqual(operations.map(\.id), output.writes)
        XCTAssertEqual(operations.map(\.xSP), [12, 11, nil, 69])
        XCTAssertEqual(operations.map(\.ySP), [19, 46, nil, 47])
        XCTAssertEqual(operations[0].marks.first[0]?.first?.symbol.name, "L")
        XCTAssertEqual(second.rules.map(\.xSP), [11, 10, 62, 68])
        XCTAssertEqual(second.rules.map(\.ySP), [17, 44, 39, 45])
        XCTAssertEqual(second.rules.map(\.heightSP), [1, 1, 150, 1])
        XCTAssertEqual(second.paintOrder, (0..<4).map { PaintStep(kind: "rule", index: $0) })
    }

    func testEmptyFirstClassZeroMarkSuppressesRestorationAndOtherClassesStayLocal() {
        let saved = TeXMarkSnapshot(top: [0: tokens("leftTop"), 3: tokens("old")])
        let live = TeXMarkSnapshot(top: [0: tokens("rightTop"), 3: tokens("new")],
                                   first: [0: tokens("rightFirst")], bottom: [0: tokens("rightBottom")])
        for name in ["", "leftFirst"] {
            let left = PageOutputMaterial(writes: [], marks: [mark("numbered", 3), mark(name), mark("later")],
                                          outputMarks: saved)
            var first = HeldPageColumn(page: page(10, 19), material: left, hasFloatingMaterial: true)
            var second = page(10, 20)
            var output = PageOutputMaterial(writes: [], marks: [], outputMarks: live)
            first.complete(with: &second, output: &output, frame: frame(10), top: nil)
            XCTAssertEqual(output.outputMarks.top[0]?.first?.symbol.name, name.isEmpty ? "rightTop" : "leftTop")
            XCTAssertEqual(output.outputMarks.first[0]?.first?.symbol.name, name.isEmpty ? "rightFirst" : name)
            XCTAssertEqual(output.outputMarks.bottom[0]?.first?.symbol.name, "rightBottom")
            XCTAssertEqual(output.outputMarks.top[3]?.first?.symbol.name, "new")
            XCTAssertEqual(second.rules.map(\.xSP), [10, 59, 70])
        }
    }

    func testNoRuleWhenBodyHeightIsExhaustedAndUnclaimedPositionsAreRemoved() throws {
        let left = PageOutputMaterial(writes: [], marks: [], outputMarks: TeXMarkSnapshot())
        var first = HeldPageColumn(page: page(1, 2, id: 18), material: left, hasFloatingMaterial: false)
        var output = left
        var second = page(3, 4)
        first.complete(with: &second, output: &output, frame: frame(height: 0), top: nil)
        let operations = try second.takeShippedOperations([], pageNumber: 1, marks: output.outputMarks)
        XCTAssertTrue(operations.isEmpty)
        XCTAssertEqual(second.rules.map(\.xSP), [1, 60])
    }

    func testSpanningFloatsPackTheirIdentifyingDepthAndUseDifferentLastGlue() throws {
        let quota = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                      topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
        let placement = FloatPlacement(type: 1, spanning: true, options: "t", boxWidth: nil, register: nil,
                                       topGlue: TeXGlue(), separationGlue: TeXGlue(), bottomGlue: TeXGlue(),
                                       floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(),
                                       nextColumn: quota, minimumText: 0, minimumTextRatio: 0)
        let boxes = [1, 2].map { id in
            TypesetFloat(material: page(0, 0), height: 10, placement: placement, noBreak: false,
                         writes: [id], source: source, naturalWidth: 107)
        }
        let gaps = [41: TeXGlue(widthSP: 6, shrink: .init(amountSP: 3)),
                    42: TeXGlue(widthSP: 8, shrink: .init(amountSP: 1))]
        let top = try FullWidthPageTop.spanning(boxes, reserve: 32, glues: gaps, frame: frame())
        // Natural height 36, shrink the first gap by 3 and the last by 1.
        XCTAssertEqual(top.height, 32)
        XCTAssertEqual(top.page.rules.map(\.ySP), [0, 14])
        XCTAssertEqual(top.writes, [1, 2])
        XCTAssertTrue(top.marks.isEmpty)
    }
}
