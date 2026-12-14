import XCTest
@testable import BarenCore

final class VerticalBreakSelectionTests: XCTestCase {
    private func line(_ height: Int64, _ depth: Int64 = 0) -> PackedVerticalNode {
        .box(StoredHorizontalBox(id: 1, material: -1, writes: [], width: 0, height: height, depth: depth))
    }

    func testPrefixKeepsHeldDepthAndExplicitPenalty() throws {
        let nodes: [PackedVerticalNode] = [line(700, 90), .penalty(50), .glue(.init(widthSP: 200)), line(500)]
        let choice = try VerticalBreak.select(nodes, target: 710, maxDepth: 40)
        XCTAssertEqual(choice.cut, 1)
        XCTAssertEqual(choice.heightAndDepth, 790)
        XCTAssertEqual(choice.penalty, 50)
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
