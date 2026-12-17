import XCTest
@testable import BarenCore

final class ColumnPackingTests: XCTestCase {
    private func pack(japanese: Bool, ragged: Bool = false) throws -> ColumnPacking {
        let skip = TeXGlue(widthSP: 4, stretch: .init(amountSP: 1))
        let notes = try ColumnPacking.Footnotes(skip: skip, totalHeight: 11, notes: [])
        return ColumnPacking(goal: 140, top: ColumnSpan(height: 2, flex: PageFlex(stretch: 1)),
                             above: ColumnSpan(height: 10, flex: PageFlex(stretch: 2)),
                             body: ColumnSpan(height: 30, flex: PageFlex(stretch: 3)),
                             below: ColumnSpan(height: 7, flex: PageFlex(stretch: 1)),
                             notes: notes, raggedBottom: ragged, japanese: japanese)
    }

    func testOrdinaryFootnotesTravelWithTheBodyBeforeTheBottomFloats() throws {
        let column = try pack(japanese: false)
        XCTAssertEqual(column.delta, 80)
        XCTAssertEqual(try column.set.offset(column.beforeBody), 30)
        let start = try XCTUnwrap(column.footnoteStart)
        // The caller moves the body and the notes by the top floats' natural 10.
        XCTAssertEqual(try start.position(from: 100, using: column.set), 100 + 36 + 70)
        XCTAssertEqual(try column.beforeBottomFloats.position(from: 100, using: column.set), 100 + 53 + 70)
    }

    func testJapaneseFootnotesFollowBothListsAndRaggedBottom() throws {
        let column = try pack(japanese: true)
        let start = try XCTUnwrap(column.footnoteStart)
        XCTAssertEqual(try start.position(from: 100, using: column.set), 100 + 53 + 80)
        XCTAssertEqual(try column.beforeBottomFloats.position(from: 100, using: column.set), 100 + 42 + 60)
        for japanese in [true, false] {
            let ragged = try pack(japanese: japanese, ragged: true)
            let beforeNotes = try XCTUnwrap(ragged.footnoteStart)
            XCTAssertEqual(beforeNotes.flex.fil, japanese ? 7 : 0)
            XCTAssertEqual(try ragged.set.offset(beforeNotes.flex), japanese ? 80 : 0)
            XCTAssertEqual(try ragged.set.offset(ragged.beforeBottomFloats.flex), 0)
        }
    }

    func testRoundingUsesTheWholePrefixAndShrinkIsFinite() throws {
        let unit = ColumnSpan(height: 10, flex: PageFlex(stretch: 1, shrink: 2))
        let column = ColumnPacking(goal: 31, top: unit, above: unit, body: unit, below: ColumnSpan(),
                                   notes: nil, raggedBottom: false, japanese: false)
        XCTAssertEqual(try column.set.offset(column.top.flex), 0)
        XCTAssertEqual(try column.set.offset(column.beforeBody), 1)
        let tight = ColumnPacking(goal: 10, top: unit, above: unit, body: unit, below: ColumnSpan(),
                                  notes: nil, raggedBottom: true, japanese: false)
        XCTAssertEqual(try tight.set.offset(tight.beforeBody), -4)
        XCTAssertEqual(try tight.beforeBottomFloats.position(from: 0, using: tight.set), 24)
        XCTAssertNil(tight.footnoteStart)
    }

    func testExactFitStillMovesTheBodyByTheNaturalTopSkip() throws {
        for height: Int64 in [0, 5] {
            let column = ColumnPacking(goal: 20 + height, top: ColumnSpan(height: height), above: ColumnSpan(),
                                       body: ColumnSpan(height: 20), below: ColumnSpan(), notes: nil,
                                       raggedBottom: false, japanese: false)
            XCTAssertEqual(column.delta, 0)
            XCTAssertEqual(column.bodyAdjustment?.top, height == 0 ? nil : height)
        }
        let invalid = TeXGlue(shrink: .init(amountSP: 1, order: 1))
        XCTAssertThrowsError(try ColumnSpan(invalid))
        XCTAssertThrowsError(try ColumnPacking.Footnotes(skip: invalid, totalHeight: 10, notes: []))
    }
}
