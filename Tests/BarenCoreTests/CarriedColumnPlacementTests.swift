import XCTest
@testable import BarenCore

final class CarriedColumnPlacementTests: XCTestCase {
    private func run(_ text: String, x: Int64) -> GlyphRun {
        GlyphRun(text: text, xSP: x, ySP: 125, sizeSP: 10, advanceSP: 4, role: "body", link: nil, source: nil)
    }

    private func io(_ id: Int) -> PageRule {
        PageRule(xSP: 7, ySP: 130, widthSP: 0, heightSP: 0, deferredIO: id)
    }

    func testLeadingSpecialAndWriteLoseOnlyTheirDiscardedSpace() throws {
        let old = PageFlex(stretch: 12, fil: 3, shrink: 7)
        let extra = PageFlex(stretch: 3, fill: 5, filll: 1, shrink: 2)
        var special = PageRule(xSP: 6, ySP: 118, widthSP: 0, heightSP: 0)
        special.positionedSpecialVerticalFlex = old + extra
        var page = BarenPage(widthSP: 50, heightSP: 200)
        page.runs = [run("A", x: 8), run("B", x: 9)]
        page.rules = [io(1), special, io(2), io(3), special, io(4)]
        page.anchors = [PageAnchor(id: "b", xSP: 9, ySP: 125)]
        page.paintOrder = [PaintStep(kind: "run", index: 0), PaintStep(kind: "rule", index: 0)]
            + (1...5).map { PaintStep(kind: "rule", index: $0) } + [PaintStep(kind: "run", index: 1)]
        var marks: [ColumnMark]?
        var writes: [Int]? = [1, 2, 3, 4]
        let cut = PageCut(boxes: 1, runs: 1, rules: 1, painted: 2, writes: 1, nativeNodes: 1)
        let start = PageCut(boxes: 1, runs: 1, rules: 4, painted: 5, writes: 3, nativeNodes: 3)
        let boxes = [
            PageBox(start: PageCut(), baseline: 12, height: 8, depth: 0, cumulativeFlex: PageFlex(), widthContribution: 7),
            PageBox(start: start, baseline: 125, height: 8, depth: 0, cumulativeFlex: old, widthContribution: 7)
        ]
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: cut, boxes: boxes, history: PageBreakHistory(), nativeLines: [],
            nativeNodes: [.emptyVBox, .emptyWrite, .emptyWrite])
        let new = PageFlex(stretch: 2, fil: 1, shrink: 3)
        var reads = 0
        func topFlex() -> PageFlex { reads += 1; return new }
        let placement = CarriedColumnPlacement(suffix, dx: 20, dy: -95, originY: 10, topFlex: topFlex())
        var next = BarenPage(widthSP: 50, heightSP: 200)
        next.runs = [run("H", x: 20)]
        var flex = [2: old, 4: old + extra]
        placement.appendPaint(to: &next, verticalIOFlex: &flex)
        XCTAssertEqual(next.runs.map(\.xSP), [20, 29])
        XCTAssertEqual(next.anchors.first?.xSP, 29)
        XCTAssertEqual(next.anchors.first?.ySP, 30)
        XCTAssertEqual(next.rules.map(\.xSP), [26, 27, 27, 26, 27])
        // The third rule has no vertical prefix. It moves with the box.
        XCTAssertEqual(next.rules.map(\.ySP), [10, 10, 35, 23, 35])
        let after = PageFlex(stretch: 5, fil: 1, fill: 5, filll: 1, shrink: 5)
        XCTAssertEqual(next.rules[0].positionedSpecialVerticalFlex, PageFlex())
        XCTAssertEqual(next.rules[3].positionedSpecialVerticalFlex, after)
        XCTAssertEqual(flex[2], PageFlex())
        XCTAssertNil(flex[3])
        XCTAssertEqual(flex[4], after)
        XCTAssertEqual(next.paintOrder?.map(\.kind), ["run", "rule", "rule", "rule", "rule", "rule", "run"])
        XCTAssertEqual(next.paintOrder?.map(\.index), [0, 0, 1, 2, 3, 4, 1])

        var moved: [PageBox] = []
        let cuts = placement.appendBoxes(to: &moved, prefix: PageCut(runs: 1, painted: 1), nativePrefixDelta: -1)
        XCTAssertEqual(cuts.boxPosition(2), 1)
        XCTAssertEqual(cuts.apply(to: start).nativeNodes, 1)
        let box = try XCTUnwrap(moved.first)
        XCTAssertEqual(box.baseline, 30)
        XCTAssertEqual(box.start.rules, 3)
        XCTAssertEqual(box.start.runs, 1)
        XCTAssertEqual(box.start.painted, 4)
        XCTAssertEqual(box.start.nativeNodes, 1)
        XCTAssertEqual(box.cumulativeFlex, new)
        XCTAssertEqual(reads, 1)
    }

    func testOneFlexRecordMovesOnceEvenIfTwoMarkersReferenceIt() throws {
        var page = BarenPage(widthSP: 50, heightSP: 200)
        page.rules = [io(7), io(7)]
        var marks: [ColumnMark]?
        var writes: [Int]? = [7, 7]
        let box = PageBox(start: PageCut(), baseline: 15, height: 8, depth: 2,
                          cumulativeFlex: PageFlex(stretch: 9), widthContribution: 5)
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(boxes: 1), boxes: [box, box], history: PageBreakHistory(),
            nativeLines: [], nativeNodes: [])
        let placement = CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10,
                                                topFlex: PageFlex(stretch: 1))
        var flex = [7: PageFlex(stretch: 10)]
        placement.appendPaint(to: &page, verticalIOFlex: &flex)
        XCTAssertEqual(flex[7], PageFlex(stretch: 2))
        XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 7])
        XCTAssertEqual(page.rules.map(\.ySP), [147, 147])
        XCTAssertEqual(suffix.writes, [7, 7])
    }

    func testLeadingWriteKeepsItsZeroPrefixWhenReferencedAgainAfterTheBox() throws {
        for hasSpecial in [false, true] {
            var page = BarenPage(widthSP: 50, heightSP: 200)
            page.rules = [io(7), io(7)]
            if hasSpecial { page.rules[0].positionedSpecialVerticalFlex = PageFlex(shrink: 6) }
            var marks: [ColumnMark]?
            var writes: [Int]? = [7, 7]
            let box = PageBox(start: PageCut(rules: 1), baseline: 15, height: 8, depth: 2,
                              cumulativeFlex: PageFlex(stretch: 9), widthContribution: 5)
            let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
                after: PageCut(boxes: 1), boxes: [box, box], history: PageBreakHistory(),
                nativeLines: [], nativeNodes: [])
            let placement = CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10,
                                                    topFlex: PageFlex(stretch: 1))
            var flex = [7: PageFlex(stretch: 10)]
            placement.appendPaint(to: &page, verticalIOFlex: &flex)
            XCTAssertEqual(flex[7], PageFlex())
            XCTAssertEqual(page.rules.compactMap(\.deferredIO), [7, 7])
            XCTAssertEqual(page.rules.map(\.ySP), [10, 147])
            XCTAssertEqual(page.rules[0].positionedSpecialVerticalFlex, hasSpecial ? PageFlex() : nil)
        }
    }

    func testBreakBeforeTopskipDoesNotReadNewGlue() throws {
        var page = BarenPage(widthSP: 50, heightSP: 200)
        var marks: [ColumnMark]?
        var writes: [Int]?
        let box = PageBox(start: PageCut(), baseline: 15, height: 8, depth: 2,
                          cumulativeFlex: PageFlex(filll: 3, shrink: 8), widthContribution: 5)
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(), boxes: [box], history: PageBreakHistory(), nativeLines: [], nativeNodes: [])
        func unexpected() throws -> PageFlex { throw BarenError("Read topskip twice") }
        let placement = try CarriedColumnPlacement(suffix, dx: 0, dy: 17, originY: 10, topFlex: unexpected())
        var moved: [PageBox] = []
        _ = placement.appendBoxes(to: &moved, prefix: PageCut(), nativePrefixDelta: 0)
        XCTAssertEqual(moved.first?.baseline, 32)
        XCTAssertEqual(moved.first?.cumulativeFlex.filll, 3)
        XCTAssertEqual(moved.first?.cumulativeFlex.shrink, 8)
    }

    private let source = SourcePoint(file: "probe.tex", line: 1, column: 2)
    private let skip = TeXGlue(widthSP: 11, stretch: .init(amountSP: 2, order: 1))

    private func carried(_ nodes: [NativeColumnNode], lines: [NativeParagraphLineMaterial] = [],
                         beforeTopSkip: Bool = false) throws -> CarriedColumnPlacement {
        var page = BarenPage(widthSP: 50, heightSP: 200)
        var marks: [ColumnMark]?
        var writes: [Int]?
        let box = PageBox(start: PageCut(), baseline: 15, height: 8, depth: 0,
                          cumulativeFlex: PageFlex(), widthContribution: 5)
        let count = beforeTopSkip ? 0 : 1
        let suffix = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(boxes: count), boxes: Array(repeating: box, count: count + 1),
            history: PageBreakHistory(), nativeLines: lines, nativeNodes: nodes)
        return CarriedColumnPlacement(suffix, dx: 20, dy: -10, originY: 2, topFlex: PageFlex(fil: 2))
    }

    func testOnlyDiscardLeadingSpacingAndKeepBothViewsOfTheLineInSync() throws {
        let line = NativeParagraphLineMaterial(width: 30, height: 8, depth: 2, shift: 3,
            source: source, precedingPenalty: 9, deferredOperations: [22], migrations: [],
            originX: 7, baseline: 30, pageIndex: 0) { _, _ in
                throw BarenError("Moving a line must not reinstall its material")
            }
        let placement = try carried([.glue(skip), .mark(.write(21), source), .penalty(7),
                                     .kern(1), .line(line), .kern(2)], lines: [line])
        var nodes: [NativeColumnNode] = [.emptyWrite]
        let delta = placement.appendNativeNodes(to: &nodes, on: 4, topSkip: skip)
        XCTAssertEqual(delta, -2) // Three discarded, one added. The output prefix is separate.
        guard nodes.count == 5, case .emptyWrite = nodes[0], case .mark(.write(21), _) = nodes[1],
              case let .glue(adjusted, nil) = nodes[2], case let .line(moved) = nodes[3],
              case .kern(2) = nodes[4] else { return XCTFail("Lost or reordered column nodes") }
        XCTAssertEqual(adjusted, TeXGlue(widthSP: 3, stretch: skip.stretch))
        XCTAssertEqual(NativeColumnMaterial.operations(in: nodes), [21, 22])
        for view in [moved, try XCTUnwrap(placement.nativeLines(on: 4).first)] {
            XCTAssertEqual(view.originX, 27)
            XCTAssertEqual(view.baseline, 20)
            XCTAssertEqual(view.pageIndex, 4)
            XCTAssertEqual(view.shift, 3)
            XCTAssertEqual(view.deferredOperations, [22])
        }
    }

    func testStoredBoxOperationsUseSnapshotOrderAndKeepRepeatedOccurrences() throws {
        let box = StoredHorizontalBox(id: 9, material: 8, writes: [7, 4, 7, 2], width: 5, height: 13, depth: 0)
        let mapping = [4: 23, 2: 99, 7: 38]
        let stored = try NativeStoredBoxMaterial.remap(box, using: mapping, at: source, shift: 17)
        XCTAssertEqual(stored.pendingOperations, [38, 23, 38, 99])
        XCTAssertEqual(stored.writeMapping, mapping)
        XCTAssertEqual(stored.shift, 17)
        XCTAssertThrowsError(try NativeStoredBoxMaterial.remap(box, using: [4: 23, 7: 38], at: source))
    }

    func testStoredBoxesAndFloatsKeepTheirOriginalOccurrences() throws {
        let stored = StoredHorizontalBox(id: 9, material: 8, writes: [4], width: 5, height: 13, depth: 0)
        let box = NativeColumnNode.box(NativeStoredBoxMaterial(box: stored, pendingOperations: [14],
                                                              source: source, shift: 2, writeMapping: [4: 14]))
        let register = NativeFloatRegister(number: 5, placement: 3, tokens: [])
        let figure = NativeColumnNode.inTextFloat(NativeFloatBox(children: [], height: 7, source: source,
                                                                 operations: [16], register: register))
        for firstBox in [true, false] {
            let placement = try carried(firstBox ? [box, figure] : [figure, box])
            var nodes: [NativeColumnNode] = []
            XCTAssertEqual(placement.appendNativeNodes(to: &nodes, on: 2, topSkip: skip), 1)
            guard nodes.count == 3, case let .glue(adjusted, nil) = nodes[0],
                  case let .box(moved) = nodes[firstBox ? 1 : 2],
                  case let .inTextFloat(carried) = nodes[firstBox ? 2 : 1] else {
                return XCTFail("Expected one skip, one box and one float")
            }
            XCTAssertEqual(adjusted, TeXGlue(widthSP: firstBox ? 0 : 4, stretch: skip.stretch))
            XCTAssertEqual(moved.box.id, 9)
            XCTAssertEqual(moved.shift, 2)
            XCTAssertEqual(moved.writeMapping, [4: 14])
            XCTAssertEqual(carried.register.number, 5)
            XCTAssertEqual(NativeColumnMaterial.operations(in: nodes), firstBox ? [14, 16] : [16, 14])
        }
    }

    func testBreakBeforeTopskipPreservesOriginalNodesIncludingUnsupportedMaterial() throws {
        let placement = try carried([.penalty(5), .glue(skip), .emptyVBox, .unsupported("probe")],
                                    beforeTopSkip: true)
        var nodes: [NativeColumnNode] = []
        XCTAssertEqual(placement.appendNativeNodes(to: &nodes, on: 1, topSkip: TeXGlue()), 0)
        guard nodes.count == 4, case .penalty(5) = nodes[0], case let .glue(kept, nil) = nodes[1],
              case .emptyVBox = nodes[2], case .unsupported("probe") = nodes[3] else {
            return XCTFail("Unexpected pruning before the first box")
        }
        XCTAssertEqual(kept, skip)
    }
}
