import XCTest
@testable import BarenCore

final class NativeColumnSplitTests: XCTestCase {
    private let source = SourcePoint(file: "column.tex", line: 5, column: 6)

    private func split(_ point: PageBreakPoint, nodes: [NativeColumnNode] = [],
                       writes: [Int] = [], anchors: [String] = [], frame: Int = 0,
                       notes: [ColumnFootnote]? = nil, route: NativeColumnRoute = .helper,
                       registers: [NativeFloatRegister] = []) throws -> NativeColumnSplit {
        let selected = try FootnoteSelection(at: point, notes: notes ?? [], allowsWaiting: true)
        return try NativeColumnSplit(at: selected, nodes: nodes, writes: writes,
            anchors: anchors.map { PageAnchor(id: $0, xSP: 1, ySP: 1) }, frameAnchors: frame,
            inTextRegisters: registers, transferredNotes: notes.map { Array($0.prefix(selected.point.cut.footnotes)) },
            route: route)
    }

    func testOnlyCustomOutputReceivesTheSuffixAndRewrittenPenalty() throws {
        let nodes: [NativeColumnNode] = [
            .mark(.write(10), source), .penalty(-50), .mark(.write(20), source), .penalty(-50)
        ]
        let point = PageBreakPoint(cut: PageCut(anchors: 2, writes: 1, nativeNodes: 1),
                                   penalty: -50, hasNativePenaltyNode: true)
        let anchors = ["frame", "body", "next"]
        let ordinary = try split(point, nodes: nodes, writes: [10, 20], anchors: anchors, frame: 1)
        XCTAssertEqual(ordinary.destinations, ["body"])
        XCTAssertTrue(NativeColumnMaterial.unsupportedNodes(ordinary.body).isEmpty)
        XCTAssertEqual(NativeColumnMaterial.operations(in: ordinary.body), [10])
        XCTAssertTrue(ordinary.suffix.isEmpty)
        XCTAssertTrue(ordinary.suffixOperations.isEmpty)

        let output = try split(point, nodes: nodes, writes: [10, 20], anchors: anchors, route: .custom)
        XCTAssertEqual(output.destinations, ["frame", "body"])
        XCTAssertEqual(output.suffixOperations, [20])
        XCTAssertEqual(NativeColumnMaterial.operations(in: output.suffix), [20])
        guard case .penalty(let first) = output.suffix.first,
              case .penalty(let last) = output.suffix.last else { return XCTFail("Missing penalty") }
        XCTAssertEqual(first, PageBreakCost.forbidden)
        XCTAssertEqual(last, -50)
    }

    func testOnlyAnEarlierRealPenaltyCanBeRewritten() throws {
        // A current source penalty is appended by the caller after output.
        let real = PageBreakPoint(cut: PageCut(), penalty: -50, hasNativePenaltyNode: true)
        XCTAssertTrue(try split(real, route: .custom).suffix.isEmpty)

        // A synthetic break with the same penalty as a following node
        // does not give the output routine ownership of that node.
        let synthetic = PageBreakPoint(cut: PageCut(), penalty: -50)
        let output = try split(synthetic, nodes: [.penalty(-50)], route: .custom)
        guard case .penalty(-50) = output.suffix.first else { return XCTFail("Changed an unrelated penalty") }
    }

    func testKernCannotAccountForAMissingOuterBox() throws {
        let point = PageBreakPoint(cut: PageCut(boxes: 1, nativeNodes: 1), penalty: 0)
        let output = try split(point, nodes: [.kern(18)])
        XCTAssertEqual(NativeColumnMaterial.unsupportedNodes(output.body),
                       ["The selected native column contains an unrepresented outer box"])
    }

    func testBottomFillFollowsTheBodyAndReturnsOnlyTheForcedPenalty() throws {
        let point = PageBreakPoint(cut: PageCut(nativeNodes: 1), penalty: -10_000, fill: .newPage(skip: -3))
        let output = try split(point, nodes: [.kern(15)], route: .custom)
        guard output.body.count == 3, case .kern(15) = output.body[0],
              case .glue(let depth, _) = output.body[1], case .glue(let fill, _) = output.body[2],
              output.suffix.count == 1, case .penalty(let penalty) = output.suffix.first else {
            return XCTFail("The fill belongs in box 255 and the forced penalty in the contribution list")
        }
        XCTAssertEqual(depth.widthSP, -3)
        XCTAssertEqual(fill.stretch.amountSP, scaledPointsPerPoint)
        XCTAssertEqual(fill.stretch.order, 1)
        XCTAssertEqual(penalty, PageBreakCost.forbidden)
    }

    private func insertion(_ id: Int, origin: ColumnFootnote.Origin) -> ColumnFootnote {
        let box = StoredHorizontalBox(id: id, material: -id, writes: [], width: 20, height: 10, depth: 0)
        var note = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 100), height: 10, depth: 0,
                                  skip: TeXGlue(), limit: 50, writes: [], source: source)
        note.insertion = NativeFootnoteInsertion(register: 254, box: box, operations: [:])
        note.canTransfer = true
        note.origin = origin
        return note
    }

    func testEveryMigratedMarkIsRemovedOnceInAdmissionOrder() throws {
        let direct = insertion(1, origin: .vertical)
        var placed = insertion(2, origin: .line)
        placed.reservation = .end(afterBox: 1)
        var held = insertion(3, origin: .afterFloat)
        held.reservation = .waiting(afterBox: 1, penalty: -10_000)
        let notes = [direct, placed, held]
        let a = NativeColumnNode.mark(.footnote(placed), source)
        let b = NativeColumnNode.mark(.footnote(held), source)
        let point = PageBreakPoint(cut: PageCut(footnotes: 3, nativeNodes: 3), penalty: 0)
        let selected = try split(point, nodes: [a, .kern(42), b], notes: notes)
        XCTAssertEqual(selected.body.count, 1)
        guard case .kern(42) = selected.body.first else { return XCTFail("Lost ordinary material") }
        for invalid: [NativeColumnNode] in [[a, b, a], [b, a, .kern(42)]] {
            XCTAssertThrowsError(try split(point, nodes: invalid, notes: notes)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point, source)
            }
        }
        XCTAssertThrowsError(try split(point, nodes: [a, .kern(42), .kern(1)], notes: notes)) {
            XCTAssertTrue($0 is BarenError)
        }
        XCTAssertThrowsError(try split(point, nodes: [a, b, .kern(42)], notes: [direct, direct, held])) {
            XCTAssertTrue($0 is BarenError)
        }
    }

    func testInsertionOnlyClearAddsAnEmptyBoxAndNoSourceWrite() throws {
        let point = PageBreakPoint(cut: PageCut(footnotes: 1), penalty: -10_001,
                                   fill: .clearInsertions(topSkip: TeXGlue(widthSP: 42)))
        let result = try split(point, notes: [insertion(1, origin: .vertical)])
        guard result.body.count == 3, case .emptyWrite = result.body[0],
              case .glue(let skip, _) = result.body[1], case .emptyVBox = result.body[2] else {
            return XCTFail("Missing the insertion wrapper")
        }
        XCTAssertEqual(skip.widthSP, 42)
        XCTAssertTrue(NativeColumnMaterial.operations(in: result.body).isEmpty)
        XCTAssertTrue(NativeColumnMaterial.unsupportedNodes(result.body).isEmpty)
    }

    func testMismatchedFloatWritesRegistersAndFrameAreStillReported() throws {
        let register = NativeFloatRegister(number: 4, placement: 17, tokens: [])
        let other = NativeFloatRegister(number: 6, placement: 17, tokens: [])
        let box = NativeFloatBox(children: [.mark(.write(5), source)], height: 24, source: source,
                                 operations: [5], register: register)
        let nodes: [NativeColumnNode] = [.inTextFloat(box)]
        let point = PageBreakPoint(cut: PageCut(boxes: 1, anchors: 1, writes: 1, nativeNodes: 1), penalty: 0)
        let good = try split(point, nodes: nodes, writes: [5], anchors: ["frame"], registers: [register])
        XCTAssertTrue(NativeColumnMaterial.unsupportedNodes(good.body).isEmpty)
        let bad = try split(point, nodes: nodes, writes: [3], anchors: ["frame"], frame: 1,
                            route: .custom, registers: [other])
        XCTAssertTrue(bad.destinations.isEmpty)
        XCTAssertEqual(NativeColumnMaterial.unsupportedNodes(bad.body), [
            "The selected column's in-text float writes do not match the page",
            "An in-text float outside the selected column is unsupported",
            "A destination in the custom page frame is unsupported"
        ])
    }
}
