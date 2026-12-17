import XCTest
@testable import BarenCore

final class CarriedPagePrefixTests: XCTestCase {
    private let write = PageRule(xSP: 3, ySP: 5, widthSP: 0, heightSP: 0, deferredIO: 7)
    private let position = PageRule(xSP: 3, ySP: 6, widthSP: 0, heightSP: 0,
                                    deferredIO: 9, savesPosition: true)

    func testPaintIndicesReferToUncutPageAndAnchorsAreReturnedOnce() throws {
        let anchor = PageRule(xSP: 0, ySP: 3, widthSP: 0, heightSP: 0, rotationAnchorID: "a")
        let prefix = try XCTUnwrap(CarriedPagePrefix(
            rules: [write, position, anchor], ruleOffset: 5,
            order: [PaintStep(kind: "colorPush", index: 42), PaintStep(kind: "rule", index: 6),
                    PaintStep(kind: "rule", index: 7), PaintStep(kind: "colorPop", index: 0),
                    PaintStep(kind: "rule", index: 5)],
            anchors: [PageAnchor(id: "a", xSP: 0, ySP: 3), PageAnchor(id: "b", xSP: 2, ySP: 9)],
            pageMarks: [.tex(TeXPageMark(number: 2, tokens: []))]))
        let marks = prefix.marks
        guard marks.count == 7,
              case .color(.push(42)) = marks[0], case .savePosition(9) = marks[1],
              case .anchor("a") = marks[2], case .color(.pop) = marks[3],
              case .write(7) = marks[4], case .anchor("b") = marks[5],
              case .pageMark(.tex(let mark)) = marks[6] else {
            return XCTFail("Expected the returned paint sequence followed by the remaining anchors and page mark")
        }
        XCTAssertEqual(mark.number, 2)
        XCTAssertEqual(marks.compactMap(\.deferredOperationID), [9, 7])
    }

    func testDestinationSurvivesSelectedBreakWithAndWithoutOtherPaint() throws {
        for paint in ["", #"\special{color rgb .25 .5 .75}\write16{PREFIX=\thepage}"#] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}\textheight=20pt
            \begin{document}
            \noindent A\par\vskip0pt plus1fil\penalty-300
            \#(paint)\hypertarget{here}{}\vskip100pt\penalty0
            \noindent B\end{document}
            """#
            let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                             fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
            XCTAssertEqual(document.pages.map { $0.anchors.map(\.id) }, [[], ["here"]])
            if !paint.isEmpty {
                XCTAssertEqual(document.messages.filter { $0.hasPrefix("PREFIX=") }, ["PREFIX=2"])
                XCTAssertNotNil(document.pages.last?.runs.first?.fillRGBComponents)
            }
        }
    }

    func testImplicitOrderKeepsOperationsButEvenAZeroSizeRuleStartsTheBody() throws {
        let prefix = try XCTUnwrap(CarriedPagePrefix(rules: [write, position], ruleOffset: 6,
                                                    order: nil, anchors: [], pageMarks: []))
        XCTAssertEqual(prefix.marks.compactMap(\.deferredOperationID), [7, 9])
        let rule = PageRule(xSP: 0, ySP: 0, widthSP: 0, heightSP: 0)
        XCTAssertNil(try CarriedPagePrefix(rules: [write, rule], ruleOffset: 6,
                                           order: nil, anchors: [], pageMarks: []))
    }

    func testIncompleteDuplicateOrOutOfRangePaintIndicesAreRejected() {
        for indices in [[], [5, 5], [4], [6], [Int.min]] {
            let order = indices.map { PaintStep(kind: "rule", index: $0) }
            XCTAssertThrowsError(try CarriedPagePrefix(rules: [write], ruleOffset: 5,
                                                        order: order, anchors: [], pageMarks: []))
        }
        XCTAssertThrowsError(try CarriedPagePrefix(rules: [], ruleOffset: 0,
                                                    order: [PaintStep(kind: "run", index: 0)],
                                                    anchors: [], pageMarks: []))
    }
}
