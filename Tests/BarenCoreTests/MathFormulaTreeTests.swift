import XCTest
@testable import BarenCore

final class MathFormulaTreeTests: XCTestCase {
    typealias Item = MathFormula.Item
    typealias Box = MathFormula.Box

    private func verify(_ layout: MathFormula.Layout, file: StaticString = #filePath, line: UInt = #line) {
        let root = layout.root
        XCTAssertEqual(root.role, .formula, file: file, line: line)
        XCTAssertEqual(root.xSP, 0, file: file, line: line)
        XCTAssertEqual(root.ySP, 0, file: file, line: line)
        XCTAssertEqual(root.widthSP, layout.widthSP, file: file, line: line)
        XCTAssertEqual(root.ascentSP, layout.ascentSP, file: file, line: line)
        XCTAssertEqual(root.descentSP, layout.descentSP, file: file, line: line)
        XCTAssertEqual(root.paintRange, layout.paint.indices, file: file, line: line)
        func visit(_ box: Box) {
            XCTAssertEqual(box.role == .atom, box.itemRange != nil, file: file, line: line)
            if box.children.isEmpty {
                if box.paintRange.isEmpty { return }
                XCTAssertEqual(box.paintRange.count, 1, file: file, line: line)
                guard layout.paint.indices.contains(box.paintRange.lowerBound) else {
                    return XCTFail("Leaf is outside the paint list", file: file, line: line)
                }
                switch layout.paint[box.paintRange.lowerBound] {
                case .glyph(let g):
                    XCTAssertNotEqual(box.role, .rule, file: file, line: line)
                    XCTAssertEqual(box.xSP, g.xSP, file: file, line: line)
                    XCTAssertEqual(box.ySP, g.ySP, file: file, line: line)
                case .rule(let r):
                    XCTAssertEqual(box.role, .rule, file: file, line: line)
                    XCTAssertEqual(box.xSP, r.xSP, file: file, line: line)
                    XCTAssertEqual(box.ySP - box.ascentSP, r.ySP, file: file, line: line)
                    XCTAssertEqual(box.widthSP, r.widthSP, file: file, line: line)
                    XCTAssertEqual(box.ascentSP, r.heightSP, file: file, line: line)
                    XCTAssertEqual(box.descentSP, 0, file: file, line: line)
                }
            } else {
                var lower = box.paintRange.lowerBound
                for child in box.children {
                    XCTAssertEqual(lower, child.paintRange.lowerBound, file: file, line: line)
                    lower = child.paintRange.upperBound
                    visit(child)
                }
                XCTAssertEqual(lower, box.paintRange.upperBound, file: file, line: line)
            }
        }
        visit(root)
    }

    func testNestedPlacementsUseFormulaCoordinatesAndPaintIndices() throws {
        let x = Item.character("x")
        let fraction = Item.fraction(numerator: [.scripts(x, upper: .character("2"), lower: .character("i"))],
                                     denominator: [.symbol("alpha"), .character("+"), .character("1")])
        let root = Item.radical(index: [.character("3")], body: .group([.accent("hat", x)]))
        let layout = try MathFormula([.delimited("langle", [fraction, .character("="), root], "rangle")]).typeset()
        verify(layout)
        let fenced = try XCTUnwrap(layout.root.children.first)
        XCTAssertEqual(fenced.children.map(\.role), [.openingDelimiter, .content, .closingDelimiter])
        let body = fenced.children[1]
        XCTAssertEqual(body.children.map(\.itemRange), [0..<1, 1..<2, 2..<3])
        let outer = try XCTUnwrap(body.children.first)
        XCTAssertEqual(outer.children.map(\.xSP), [491521, 570164, 2120496])
        XCTAssertEqual(outer.children.map(\.widthSP), [78643, 1550332, 78643])
        XCTAssertEqual(outer.children.map(\.paintRange), [1..<1, 1..<8, 8..<8])
        let stack = try XCTUnwrap(outer.children.first { $0.role == .fraction })
        XCTAssertEqual(stack.children.map(\.role), [.numerator, .rule, .denominator])
        XCTAssertEqual(stack.children.map(\.paintRange), [1..<4, 4..<5, 5..<8])
        let top = try XCTUnwrap(stack.children.first?.children.first)
        XCTAssertEqual(top.children.map(\.role), [.nucleus, .superscript, .subscript])
        XCTAssertEqual(top.xSP, 1011051)
        XCTAssertEqual(top.ySP, -443356)
        XCTAssertEqual(stack.children.last?.ySP, 449544)
        let radical = try XCTUnwrap(body.children.last)
        XCTAssertEqual(radical.children.map(\.role), [.rootIndex, .radical])
        let sign = try XCTUnwrap(radical.children.last)
        XCTAssertEqual(sign.children.map(\.role), [.radicalSign, .rule, .radicand])
        let accent = try XCTUnwrap(sign.children.last?.children.first)
        XCTAssertEqual(accent.children.map(\.role), [.accent, .nucleus])
    }

    func testNestedBarsLimitsAndEmptyBoxes() throws {
        let x = Item.character("x")
        let sum = Item.scripts(.largeOperator("sum"), upper: .symbol("infty"), lower: .character("0"))
        let integral = Item.scripts(.largeOperator("int"), upper: x)
        let over = Item.overline(.underline(.group([sum, .space(.thin), integral])))
        let layout = try MathFormula([x, over, .group([]), .overline(.group([.space(.negativeThin)]))]).typeset()
        verify(layout)
        let bar = layout.root.children[1]
        XCTAssertEqual(bar.children.map(\.role), [.rule, .nucleus])
        let inner = try XCTUnwrap(bar.children.last)
        XCTAssertEqual(inner.children.map(\.role), [.nucleus, .rule])
        let terms = try XCTUnwrap(inner.children.first)
        XCTAssertEqual(terms.children.first?.children.map(\.role), [.upperLimit, .nucleus, .lowerLimit])
        XCTAssertEqual(terms.children.last?.children.map(\.role), [.nucleus, .superscript])
        XCTAssertEqual(layout.root.children.last?.paintRange.count, 0)
        verify(try MathFormula([over, over]).typeset(.init(style: .text)))
        verify(try MathFormula([.fraction(numerator: [], denominator: [])]).typeset())
    }

    func testOriginRangesSurviveChoicesAndLigatureReplacement() throws {
        let x = Item.character("x"), grave = Item.character("\u{60}")
        let choice = Item.choice(display: [x, x], text: [], script: [x], scriptscript: [])
        let layout = try MathFormula([grave, grave, choice, .style(.text), choice, .space(.thin), x]).typeset()
        verify(layout)
        XCTAssertEqual(layout.root.children.map(\.itemRange), [0..<2, 2..<3, 2..<3, 6..<7])
        let nested = Item.choice(display: [choice, .style(.text), choice], text: [], script: [], scriptscript: [])
        let expanded = try MathFormula([nested, choice, x]).typeset()
        verify(expanded)
        XCTAssertEqual(expanded.root.children.map(\.itemRange), [0..<1, 0..<1, 2..<3])
    }

    func testExtensibleDelimiterPiecesAndStackedScripts() throws {
        let x = Item.character("x")
        var tall = x
        for _ in 0..<8 { tall = .fraction(numerator: [tall], denominator: [x]) }
        let layout = try MathFormula([.delimited("lbrace", [tall], "rbrace")]).typeset()
        verify(layout)
        let left = try XCTUnwrap(layout.root.children.first?.children.first)
        XCTAssertGreaterThan(left.children.count, 2)
        XCTAssertTrue(left.children.allSatisfy { $0.role == .piece })
        verify(try MathFormula([.scripts(.accent("hat", x), upper: tall, lower: x)]).typeset())
    }

    func testDocumentBoxesDoNotRetainPlacementTrees() throws {
        let metrics = try TeXFontMetrics(data: Baren.resource("barenroman", "tfm"))
        let box = try DisplayMath.typeset(#"\left(\frac{x^2}{\sqrt{y}}\right)"#, sizeSP: 655360,
                                         metrics: metrics, parameters: .init(usesComputerModern: true))
        XCTAssertFalse(box.paintOrder.isEmpty)
        XCTAssertTrue(box.placements.isEmpty)
    }
}
