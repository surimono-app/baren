import XCTest
@testable import BarenCore

final class FootnoteAdmissionTests: XCTestCase {
    private func note(_ height: Int64, limit: Int64 = 40, order: Int = 0) -> ColumnFootnote {
        ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: height, depth: 0,
            skip: TeXGlue(widthSP: 8, shrink: .init(amountSP: 2, order: order)), limit: limit, writes: [],
            source: SourcePoint(file: "note.tex", line: 1, column: 1))
    }

    private func request(used: Int64 = 20, classHeight: Int64 = 0, boxes: Int = 2,
                         beforePage: Bool = false, stock: Bool = true, singleColumn: Bool = true) -> FootnoteAdmission {
        FootnoteAdmission(bodyHeight: 50, available: 36, used: used, shrink: 2, classHeightBefore: classHeight,
            boxCount: boxes, beforePage: beforePage, unheldStock: stock, singleColumn: singleColumn)
    }

    func testFirstSkipIsChargedOnlyOnceAndClassLimitExcludesIt() throws {
        let first = note(10, limit: 10)
        guard case .reserve(.whole, 8) = try request().decide(first, admitted: [], history: .init()) else {
            return XCTFail("The first skip and the note fit with exactly two units of shrink")
        }
        XCTAssertThrowsError(try request().decide(note(11), admitted: [], history: .init()))
        let later = request(classHeight: 10)
        guard case .reserve(.whole, 0) = try later.decide(note(18, limit: 28), admitted: [first], history: .init()) else {
            return XCTFail("A second skip was charged")
        }
        XCTAssertThrowsError(try later.decide(note(18, limit: 27), admitted: [first], history: .init()))
    }

    func testInsertionGlueIsValidatedAtTheStartOfTheClass() throws {
        let bad = note(10, order: 1)
        XCTAssertThrowsError(try request().decide(bad, admitted: [], history: .init())) {
            XCTAssertTrue(String(describing: $0).contains("Infinite shrink"))
        }
        guard case .reserve(.whole, 0) = try request(classHeight: 10).decide(bad, admitted: [note(10)], history: .init()) else {
            return XCTFail("Only the first note provides the glue")
        }
    }

    func testRetryRequiresAnInteriorCutAndDoesNotBypassTheClassLimit() throws {
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1), penalty: 0), cost: 2)
        guard case .retry(let cut) = try request().decide(note(11), admitted: [], history: history) else {
            return XCTFail("Expected an earlier break")
        }
        XCTAssertEqual(cut.cut.boxes, 1)
        XCTAssertThrowsError(try request().decide(note(11, limit: 10), admitted: [], history: history))
        XCTAssertThrowsError(try request().decide(note(51, limit: 60), admitted: [], history: history))
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 2), penalty: 0), cost: 0)
        XCTAssertThrowsError(try request().decide(note(11), admitted: [], history: history))
    }

    private func migrated(_ lines: Int) -> ColumnFootnote {
        let line = StoredHorizontalBox(id: 1, material: -1, writes: [], width: 5, height: 10, depth: 0)
        let list: [PackedVerticalNode] = lines == 1 ? [.box(line)] : [.box(line), .penalty(0), .box(line)]
        var insertion = note(Int64(lines * 10))
        let box = StoredHorizontalBox(id: 2, material: -2, writes: [], verticalList: list,
                                      width: 5, height: insertion.height, depth: 0)
        insertion.insertion = NativeFootnoteInsertion(register: 254, box: box, operations: [:])
        insertion.singleBox = lines == 1
        insertion.canTransfer = true
        insertion.migratedFromLine = true
        return insertion
    }

    func testOverfullLineReservesItsEndOnlyForUnheldSingleColumnOutput() throws {
        let insertion = migrated(1)
        guard case .reserve(.end(2), 8) = try request(used: 40).decide(insertion, admitted: [], history: .init()) else {
            return XCTFail("The end of the box is the only candidate")
        }
        for other in [request(used: 40, stock: false), request(used: 40, singleColumn: false),
                      request(used: 40, boxes: 0)] {
            XCTAssertThrowsError(try other.decide(insertion, admitted: [], history: .init()))
        }
    }

    func testInteriorSplitNeedsAPageAndAnEarlierBreakInTheSameClass() throws {
        let two = migrated(2)
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1), penalty: 0), cost: 10)
        guard case .reserve(.prefix(2, let cut), 8) = try request().decide(two, admitted: [], history: history) else {
            return XCTFail("Expected only a prefix to be charged")
        }
        XCTAssertEqual(cut.heightAndDepth, 10)
        XCTAssertEqual(cut.penalty, 0)
        XCTAssertThrowsError(try request(beforePage: true).decide(two, admitted: [], history: history))
        XCTAssertThrowsError(try request(stock: false).decide(two, admitted: [], history: history))
        XCTAssertThrowsError(try request().decide(two, admitted: [], history: .init()))
        XCTAssertThrowsError(try request(classHeight: 10).decide(two, admitted: [note(10)], history: history))
    }

    func testEndAtAFiniteBreakHoldsOnlyTheFollowingCost() throws {
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1), penalty: 0), cost: 0)
        let candidate = request(used: 26)
        var first = migrated(1)
        guard case .reserve(let end, 8) = try candidate.decide(first, admitted: [], history: history) else {
            return XCTFail("The line alone fits, but the insertion must wait for the next cut")
        }
        first.reservation = end
        XCTAssertEqual(first.insertionPenalty, -10_000)
        var next = migrated(1)
        next.floatCost = 15_000
        let follow = request(used: 26, classHeight: 10)
        guard case .reserve(let held, 0) = try follow.decide(next, admitted: [first], history: history) else {
            return XCTFail("Only the first insertion charges a skip")
        }
        next.reservation = held
        XCTAssertEqual(next.insertionPenalty, 5_000)
        XCTAssertEqual(next.reservedHeight, 0)
        XCTAssertEqual(PageBreakMetrics.reservedByNotes([first, next][...]), 18)
        let last = try follow.decide(next, admitted: [first, next], history: history)
        guard case .reserve(.waiting(afterBox: 2, penalty: 20_000), 0) = last else {
            return XCTFail("The floating costs must accumulate in source order")
        }
        XCTAssertThrowsError(try follow.decide(note(2), admitted: [first], history: history))
        XCTAssertThrowsError(try request(boxes: 3).decide(next, admitted: [first], history: history))
    }

    func testSelectionValidatesCountsAndSeparatesHeldMarksFromLaterCallers() throws {
        var first = migrated(1)
        first.reservation = .end(afterBox: 2)
        var held = migrated(1)
        held.reservation = .waiting(afterBox: 2, penalty: -10_000)
        let notes = [first, held, migrated(1)]
        func select(_ count: Int, allowsWaiting: Bool = true) throws -> FootnoteSelection {
            let point = PageBreakPoint(cut: PageCut(boxes: 2, footnotes: count), penalty: 0)
            return try FootnoteSelection(at: point, notes: notes, allowsWaiting: allowsWaiting)
        }
        XCTAssertThrowsError(try select(-1))
        XCTAssertThrowsError(try select(4))
        XCTAssertThrowsError(try select(2, allowsWaiting: false))
        let current = try select(2)
        XCTAssertEqual(current.point.cut.footnotes, 1)
        XCTAssertEqual(current.heldMarkIDs, [2])
        XCTAssertEqual(current.carriedNotes.map(\.migratedFromLine), [false, true])
        let earlier = try select(0)
        XCTAssertTrue(earlier.heldMarkIDs.isEmpty)
        XCTAssertEqual(earlier.carriedNotes.map(\.migratedFromLine), [true, true, true])
    }

    func testZeroHeightFitsEvenOverfullUnlessTheClassIsAlreadySplit() throws {
        let full = request(used: 60)
        guard case .reserve(.whole, 8) = try full.decide(note(0), admitted: [], history: .init()) else {
            return XCTFail("A zero-height note does not require a split")
        }
        var previous = note(10)
        previous.reservation = .end(afterBox: 2)
        XCTAssertThrowsError(try full.decide(note(0), admitted: [previous], history: .init()))
    }

    func testEndAndPrefixReserveDifferentHeightsAndPenalties() {
        var insertion = note(9)
        insertion.reservation = .end(afterBox: 2)
        XCTAssertEqual(insertion.reservedHeight, 9)
        XCTAssertEqual(insertion.insertionPenalty, -10_000)
        insertion.reservation = .prefix(afterBox: 2, cut: .init(cut: 1, heightAndDepth: 5, penalty: 37))
        XCTAssertEqual(insertion.reservedHeight, 5)
        XCTAssertEqual(insertion.insertionPenalty, 37)
    }
}
