import XCTest
@testable import BarenCore

final class VerticalBreakSelectionTests: XCTestCase {
    private func line(_ height: Int64, _ depth: Int64 = 0) -> PackedVerticalNode {
        .box(StoredHorizontalBox(id: 1, material: -1, writes: [], width: 0, height: height, depth: depth))
    }

    func testMetricSlicesKeepSourceIndicesAndKernLookahead() throws {
        let nodes: [PackedVerticalNode] = [
            line(30_000), line(10, 4), .kern(100), .glue(.init(widthSP: 200)), line(700)
        ]
        let items = nodes.map(VerticalBreak.Item.init)
        let cut = try VerticalBreak.select(items: items[1...], target: 10, maxDepth: 4)
        XCTAssertEqual(cut.cut, 2)
        XCTAssertEqual(cut.heightAndDepth, 14)
        let end = try VerticalBreak.select(items: items[1...2], target: 200, maxDepth: 4)
        XCTAssertEqual(end.cut, 3)
        XCTAssertEqual(end.heightAndDepth, 114)
        let empty = try VerticalBreak.select(items: items[3..<3], target: 0, maxDepth: 0)
        XCTAssertEqual(empty.cut, 3)
        XCTAssertEqual(empty.penalty, -10_000)
    }

    func testPackedRuleAndWriteCanBreakBeforeGlue() throws {
        let point = SourcePoint(file: "main.tex", line: 1, column: 1)
        let nodes: [PackedVerticalNode] = [
            .rule(width: nil, height: 10, depth: 5, point: point),
            .deferredIO(2, savesPosition: true, point),
            .glue(.init(widthSP: 100))
        ]
        let choice = try VerticalBreak.select(nodes, target: 10, maxDepth: 5)
        XCTAssertEqual(choice.cut, 2)
        XCTAssertEqual(choice.heightAndDepth, 15)
    }

    func testSpecialAllowsGlueBreakButPreviousDepthDoesNot() throws {
        let gap: VerticalBreak.Item = .glue(.init(widthSP: 100))
        for (item, expected) in [(VerticalBreak.Item.mark, 1), (.previousDepth, 2)] {
            let choice = try VerticalBreak.select(items: [item, gap], target: 0, maxDepth: 10)
            XCTAssertEqual(choice.cut, expected)
        }
    }

    func testPrefixKeepsHeldDepthAndExplicitPenalty() throws {
        let nodes: [PackedVerticalNode] = [line(700, 90), .penalty(50), .glue(.init(widthSP: 200)), line(500)]
        let choice = try VerticalBreak.select(nodes, target: 710, maxDepth: 40)
        XCTAssertEqual(choice.cut, 1)
        XCTAssertEqual(choice.heightAndDepth, 790)
        XCTAssertEqual(choice.penalty, 50)
        let sliced = try VerticalBreak.select(items: ([line(1)] + nodes).map(VerticalBreak.Item.init)[1...],
                                              target: 710, maxDepth: 40)
        XCTAssertEqual(sliced.cut, 2)
        XCTAssertEqual(sliced.heightAndDepth, choice.heightAndDepth)
        XCTAssertEqual(sliced.penalty, choice.penalty)
    }

    func testGlueAndImplicitEndHaveDifferentInsertionPenalties() throws {
        let nodes: [PackedVerticalNode] = [line(700, 50), .glue(.init(widthSP: 200)), line(500, 10)]
        let partial = try VerticalBreak.select(nodes, target: -10, maxDepth: 40)
        XCTAssertEqual(partial.cut, 1)
        XCTAssertEqual(partial.heightAndDepth, 750)
        XCTAssertEqual(partial.penalty, 0)
        let full = try VerticalBreak.select(nodes, target: 1500, maxDepth: 40)
        XCTAssertEqual(full.cut, 3)
        XCTAssertEqual(full.heightAndDepth, 1460)
        XCTAssertEqual(full.penalty, -10000)
    }
}
