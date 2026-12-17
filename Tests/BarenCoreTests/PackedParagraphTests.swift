import BarenParagraph
import XCTest
@testable import BarenCore

final class PackedParagraphTests: XCTestCase {
    private let point = SourcePoint(file: "packed.tex", line: 1, column: 1)
    private let size: Int64 = 655_360
    private let shape = LineMeasure(indentSP: 0, widthSP: 10)

    private func marker(_ mark: LayoutMark) -> Fragment {
        Fragment(mark: mark, text: "", source: point, link: nil, size: size, width: 0)
    }

    func testPenaltyAdjustmentsAndWriteListsBelongToEachStoredLine() throws {
        var paragraph = PackedParagraph(source: point)
        var first = ParagraphWord()
        first.fragments = [marker(.write(8)), marker(.savePosition(12))]
        first.verticalAdjustments = [11, 17]
        var leader = Fragment(text: "", source: point, link: nil, size: size, width: 0)
        leader.leader = HorizontalLeader(alignment: .aligned, width: 1, height: 1, depth: 0,
                                         fragments: [marker(.write(19))])
        var raw = first
        raw.fragments.insert(leader, at: 1)
        paragraph.append(first, raw: raw, precedingPenalty: 0, measure: shape, height: 7, depth: 3, size: size)
        var second = ParagraphWord()
        second.fragments = [marker(.write(21))]
        paragraph.append(second, raw: nil, precedingPenalty: -777, measure: shape, height: 8, depth: 2, size: size)

        XCTAssertEqual(paragraph.lines.count, 2)
        let firstLine = try XCTUnwrap(paragraph.lines.first)
        XCTAssertEqual(firstLine.fragmentCount, 6) // two operations, padding, three raw nodes
        XCTAssertEqual(firstLine.raw?.width, 0)
        let a = firstLine.box(id: 40)
        XCTAssertEqual(a.material, 40)
        XCTAssertEqual(a.writes, [8, 12])
        XCTAssertEqual(a.rawWrites, [8, 19, 12])
        XCTAssertEqual(a.precedingPenalty, 0)
        XCTAssertEqual(a.trailingAdjustments, [11, 17])
        XCTAssertEqual([a.width, a.height, a.depth], [10, 7, 3])
        let lastLine = try XCTUnwrap(paragraph.lines.last)
        XCTAssertNil(lastLine.raw)
        XCTAssertEqual(lastLine.fragmentCount, 2)
        let b = lastLine.box(id: 41)
        XCTAssertEqual(b.writes, [21])
        XCTAssertEqual(b.rawWrites, [])
        XCTAssertEqual(b.precedingPenalty, -777)
        XCTAssertEqual(b.trailingAdjustments, [])
        XCTAssertEqual([b.width, b.height, b.depth], [10, 8, 2])
    }

    func testExactWidthDoesNotAppendAZeroKernOrChargeAnExtraFragment() throws {
        var paragraph = PackedParagraph(source: point)
        var exact = ParagraphWord()
        exact.width = 10
        exact.fragments = [Fragment(text: "X", source: point, link: nil, size: size, width: 10)]
        paragraph.append(exact, raw: exact, precedingPenalty: 5, measure: shape, height: 6, depth: 4, size: size)
        let line = try XCTUnwrap(paragraph.lines.first)
        XCTAssertEqual(line.packed.fragments.map(\.width), [10])
        XCTAssertEqual(line.fragmentCount, 2)
    }

    func testPaddingUsesTheParagraphSourceOnlyForEmptyLinesAndLeavesRawWidthAlone() throws {
        var paragraph = PackedParagraph(source: point)
        let end = SourcePoint(file: "packed.tex", line: 2, column: 7)
        var overfull = ParagraphWord()
        overfull.width = 16
        overfull.fragments = [Fragment(text: "A", source: end, link: nil, size: size, width: 16)]
        paragraph.append(overfull, raw: overfull, precedingPenalty: 12, measure: shape, height: 7, depth: 2, size: size)
        paragraph.append(ParagraphWord(), raw: nil, precedingPenalty: 34, measure: shape, height: 0, depth: 0, size: size)
        let line = try XCTUnwrap(paragraph.lines.first)
        XCTAssertEqual(line.packed.fragments.map(\.width), [16, -6])
        XCTAssertEqual(line.packed.fragments.last?.source, end)
        XCTAssertEqual(line.raw?.width, 16)
        XCTAssertEqual(line.raw?.fragments.map(\.width), [16])
        let empty = try XCTUnwrap(paragraph.lines.last)
        XCTAssertEqual(empty.packed.fragments.map(\.width), [10])
        XCTAssertEqual(empty.packed.fragments.first?.source, point)
    }
}
