import XCTest
@testable import BarenCore

final class PackedColumnFootnotesTests: XCTestCase {
    private func column(goal: Int64, notes: Bool) throws -> ColumnPacking {
        let skip = TeXGlue(widthSP: 2, stretch: .init(amountSP: 1))
        let span = try ColumnPacking.Footnotes(skip: skip, totalHeight: 15, notes: [])
        return ColumnPacking(goal: goal, top: ColumnSpan(), above: ColumnSpan(),
                             body: ColumnSpan(height: 10), below: ColumnSpan(),
                             notes: notes ? span : nil, raggedBottom: false, japanese: false)
    }

    func testRunningSeparatorAndDeferredWritesFollowTheSelectedColumn() throws {
        var ink = BarenPage(widthSP: 10, heightSP: 20)
        ink.rules.append(PageRule(xSP: 1, ySP: 0, widthSP: 2, heightSP: 1))
        let separator = FootnoteSeparator(page: ink, height: 3, runningRules: [0])
        let column = try column(goal: 28, notes: true)
        var packed = try XCTUnwrap(PackedColumnFootnotes(separator: separator, packing: column, origin: 100))
        XCTAssertEqual(packed.top, 115)
        packed.resolveWidth(45)

        let source = SourcePoint(file: "notes.tex", line: 1, column: 1)
        let first = ColumnFootnote(page: ink, height: 4, depth: 2, skip: TeXGlue(),
                                   limit: 100, writes: [3, 4], source: source)
        let second = ColumnFootnote(page: ink, height: 3, depth: 1, skip: TeXGlue(),
                                    limit: 100, writes: [5], source: source)
        var page = BarenPage(widthSP: 100, heightSP: 200)
        var writes = [2]
        packed.place([first, second], in: &page, x: 20, writes: &writes)
        XCTAssertEqual(page.rules.map(\.ySP), [115, 122, 127])
        XCTAssertEqual(page.rules.map(\.xSP), [21, 21, 21])
        XCTAssertEqual(page.rules.map(\.widthSP), [45, 2, 2])
        XCTAssertEqual(writes, [2, 3, 4, 5])
        XCTAssertEqual(separator.page.rules.first?.widthSP, 2)

        let next = try self.column(goal: 25, notes: true)
        let other = try XCTUnwrap(PackedColumnFootnotes(separator: separator, packing: next, origin: 0))
        XCTAssertEqual(other.top, 12)
        XCTAssertNil(other.adjustment)
        XCTAssertEqual(other.separator.runningRules, [0])
    }

    func testCarryRoundingAcrossInvisibleAndVisibleInsertions() throws {
        let glue = TeXGlue(stretch: .init(amountSP: 1))
        let set = PageGlueSet(delta: 2, flex: PageFlex(stretch: 3))
        var adjustment = PackedColumnFootnotes.Adjustment(set: set, prefix: PageFlex(stretch: 1), initial: 1)
        // 2/3 and 4/3 both round to 1. Even an insertion without ink
        // contributes to the column's subsequent glue positions.
        XCTAssertEqual(try adjustment.offsets(in: [.glue(glue)], starts: nil), [:])
        XCTAssertEqual(try adjustment.offsets(in: [.kern(0), .glue(glue), .kern(0)],
                                              starts: [0: 3, 2: 5]), [5: 1])
        XCTAssertEqual(try adjustment.offsets(in: [.kern(0)], starts: [0: 0]), [0: 1])
    }

    func testShrinkIsCappedAtTheAvailableAmount() throws {
        let set = PageGlueSet(delta: -8, flex: PageFlex(shrink: 3))
        var adjustment = PackedColumnFootnotes.Adjustment(set: set, prefix: PageFlex(shrink: 1), initial: -1)
        let glue = TeXGlue(shrink: .init(amountSP: 2))
        XCTAssertEqual(try adjustment.offsets(in: [.glue(glue), .kern(0)], starts: [1: 4]), [4: -2])
    }

    func testPackingWithoutAnInsertionDoesNotSupplyAPosition() throws {
        let empty = try column(goal: 20, notes: false)
        XCTAssertNil(try PackedColumnFootnotes(separator: nil, packing: empty, origin: 100))
        XCTAssertThrowsError(try PackedColumnFootnotes(separator: FootnoteSeparator(), packing: empty, origin: 0))
    }
}
