import XCTest
@testable import BarenCore

final class FootnoteAdmissionTests: XCTestCase {
    private func note(_ height: Int64, limit: Int64 = 40, order: Int = 0) -> ColumnFootnote {
        ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: height, depth: 0,
            skip: TeXGlue(widthSP: 8, shrink: .init(amountSP: 2, order: order)), limit: limit, writes: [],
            source: SourcePoint(file: "note.tex", line: 1, column: 1))
    }

    private func request(used: Int64 = 20, classHeight: Int64? = nil, boxes: Int = 2,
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

    func testInterleavedInsertionClassesHaveIndependentSkipsLimitsAndCutCosts() throws {
        func box(_ index: Int, height: Int64, order: Int = 0) -> ColumnFootnote {
            var value = note(height, limit: 10, order: order)
            value.insertion = NativeFootnoteInsertion(register: index, box: .emptyVerticalBox(id: index), operations: [:])
            return value
        }
        let first = box(199, height: 0)
        let second = box(254, height: 10)
        let third = box(199, height: 10, order: 1)
        var totals = InsertionTotals([first])
        XCTAssertEqual(totals.height(for: third), 0)
        XCTAssertNil(totals.height(for: second))
        XCTAssertThrowsError(try request().decide(box(254, height: 1, order: 1), admitted: [first], history: .init()))
        guard case .reserve(.whole, 8) = try request(classHeight: totals.height(for: second), singleColumn: false)
            .decide(second, admitted: [first], history: .init()) else { return XCTFail("Missing second class skip") }
        totals.append(second)
        guard case .reserve(.whole, 0) = try request(classHeight: totals.height(for: third), singleColumn: false)
            .decide(third, admitted: [first, second], history: .init()) else { return XCTFail("Duplicate skip") }
        totals.append(third)
        let notes = [first, second, third]
        var layout = ParagraphLayout(metrics: try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm)))
        try layout.consume(.classDocument)
        let goal: Int64 = 100 * 65_536
        try layout.consume(.dimension("textheight", goal))
        for (item, reserved, shrink) in [(first, 8, 2), (second, 26, 4), (third, 36, 4)] {
            try layout.consume(.columnFootnote(item))
            XCTAssertEqual(layout.currentPageDimensions.goal, goal - Int64(reserved))
            XCTAssertEqual(layout.currentPageDimensions.shrink, Int64(shrink))
        }
        try layout.consume(.columnEnlargement(10, first.source))
        XCTAssertEqual(layout.currentPageDimensions.goal, goal - 26)

        XCTAssertEqual(totals.reserved, 36)
        XCTAssertEqual(totals.flex.shrink, 4)
        XCTAssertEqual((0...3).map { PageBreakMetrics.reservedByNotes(notes.prefix($0)) }, [0, 8, 26, 36])
        XCTAssertThrowsError(try request(classHeight: totals.height(for: second))
            .decide(second, admitted: notes, history: .init()))

        let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 0, shrinkAdjustment: 0,
                                       footnoteReserve: totals.reserved, insertionFlex: totals.flex)
        for (count, width) in [56, 50, 34, 24].enumerated() {
            var point = PageBreakPoint(cut: PageCut(footnotes: count), penalty: 0, trailingWidth: Int64(width))
            XCTAssertLessThan(metrics.score(point, boxes: [], footnotes: notes), PageBreakCost.awful)
            point.trailingWidth += 1
            XCTAssertEqual(metrics.score(point, boxes: [], footnotes: notes), PageBreakCost.awful)
        }
    }

    func testOnePendingSplitCannotCarryAnotherInsertionClass() throws {
        var first = migrated(1)
        first.reservation = .end(afterBox: 2)
        var other = migrated(1)
        other.insertion = NativeFootnoteInsertion(register: 199, box: try XCTUnwrap(first.insertion?.box),
                                                   operations: [:])
        let same = migrated(1)
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1), penalty: 0), cost: 0)
        guard case .reserve(.waiting, 0) = try request(classHeight: 10).decide(same, admitted: [first], history: history) else {
            return XCTFail("The same register must wait for its split")
        }
        XCTAssertThrowsError(try request().decide(other, admitted: [first], history: history))
        var incoming = [migrated(1), other]
        let metrics = PageBreakMetrics(goal: 10, origin: 0, maxDepth: 0, shrinkAdjustment: 0, footnoteReserve: 36)
        let cuts = PageCutTranslation(cut: PageCut(boxes: 1), prefix: PageCut(), nativePrefixDelta: 0)
        let line = PageBox(start: PageCut(), baseline: 5, height: 5, depth: 0,
                           cumulativeFlex: PageFlex(), widthContribution: 6)
        var control = [migrated(1), same]
        try metrics.remeasureCarriedNote(from: [first, same], translating: cuts, boxes: [line], footnotes: &control)
        XCTAssertEqual(control[0].reservation.callerBox, 1)
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [first, other], translating: cuts,
                                                              boxes: [line], footnotes: &incoming))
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
        insertion.origin = .line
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
        let later = try request(boxes: 3).decide(next, admitted: [first], history: history)
        guard case .reserve(.waiting(afterBox: 3, penalty: 5_000), 0) = later else {
            return XCTFail("Waiting after a second box must preserve its own caller")
        }
        XCTAssertThrowsError(try request(boxes: 1).decide(next, admitted: [first], history: history))
    }

    func testAnotherCarryRemeasuresBothNotesAtTheTranslatedCaller() throws {
        let cuts = PageCutTranslation(cut: PageCut(boxes: 1), prefix: PageCut(), nativePrefixDelta: 0)
        func box(_ baseline: Int64) -> PageBox {
            PageBox(start: PageCut(), baseline: baseline, height: 1, depth: 0,
                    cumulativeFlex: PageFlex(fil: 1), widthContribution: 1)
        }
        for lines in 1...2 {
            var first = migrated(1)
            var second = migrated(lines)
            first.reservation = .end(afterBox: 3)
            second.reservation = .waiting(afterBox: 3, penalty: -10_000)
            let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 2, shrinkAdjustment: 0,
                                           footnoteReserve: 18 + second.height)
            let admitted = [migrated(1), migrated(lines)]
            var middle = admitted
            try metrics.remeasureCarriedNote(from: [first, second], translating: cuts,
                                             boxes: [box(5), box(26)], footnotes: &middle)
            XCTAssertNil(middle[0].splitAfterBox)
            XCTAssertEqual(middle[1].splitAfterBox, 2)

            var final = admitted
            try metrics.remeasureCarriedNote(from: middle, translating: cuts,
                                             boxes: [box(26)], footnotes: &final)
            XCTAssertNil(final[0].splitAfterBox)
            XCTAssertEqual(final[1].splitAfterBox, 1)
            XCTAssertEqual(final[1].reservedHeight, 10)
            XCTAssertEqual(final[1].insertionPenalty, lines == 1 ? -10_000 : 0)
            // The first insertion no longer fits either. Do not quietly
            // keep the full pair when another split would be necessary.
            final = admitted
            XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: middle, translating: cuts,
                                                                  boxes: [box(45)], footnotes: &final))
        }
    }

    func testLaterBoxUsesTheBestInteriorBreakWithoutLosingItsCaller() throws {
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1, footnotes: 1), penalty: 0), cost: 0)
        let candidate = request(used: 30, classHeight: 10)
        let first = migrated(1)
        var next = migrated(1)
        next.origin = .vertical
        guard case .reserve(.end(2), 0) = try candidate.decide(next, admitted: [first], history: history) else {
            return XCTFail("A later insertion does not charge a second class skip")
        }

        var otherClass = migrated(1)
        otherClass.insertion = NativeFootnoteInsertion(register: 253, box: try XCTUnwrap(first.insertion?.box),
                                                       operations: [:])
        guard case .retry = try candidate.decide(next, admitted: [first, otherClass], history: history) else {
            return XCTFail("An unlike insertion class cannot share the pending split")
        }

        // The same box in a second column must still fit the class limit.
        next.readmit(using: FootnoteRegisters(register: 254, skip: .init(), limit: 19, emptyBox: true))
        XCTAssertThrowsError(try candidate.decide(next, admitted: [first], history: history))
        let other = request(used: 30, classHeight: 10, singleColumn: false)
        guard case .retry = try other.decide(migrated(1), admitted: [first], history: history) else {
            return XCTFail("Only a single stock column can defer this decision")
        }
    }

    func testResplittingALaterSiblingChargesFloatingCostsInOrder() throws {
        let cuts = PageCutTranslation(cut: PageCut(boxes: 1), prefix: PageCut(), nativePrefixDelta: 0)
        let metrics = PageBreakMetrics(goal: 0, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 48)
        let line = PageBox(start: PageCut(), baseline: 25, height: 8, depth: 0,
                           cumulativeFlex: PageFlex(), widthContribution: 6)
        let admitted = (0..<4).map { _ in migrated(1) }
        var originals = admitted
        for i in 0..<3 { originals[i].reservation = .measured(afterBox: 2) }
        originals[3].reservation = .end(afterBox: 2)
        originals[2].floatCost = 16_000
        originals[3].floatCost = 5_000
        var incoming = admitted
        try metrics.remeasureCarriedNote(from: originals, translating: cuts, boxes: [line], footnotes: &incoming)
        XCTAssertEqual(incoming.map(\.insertionPenalty), [0, -10_000, 6_000, 11_000])
        XCTAssertEqual(incoming.map(\.reservedHeight), [10, 10, 0, 0])
        XCTAssertEqual(PageBreakMetrics.reservedByNotes(incoming[...]), 28)
        func forcedBreak(_ count: Int) -> Int64 {
            PageBreakCost.score(total: 10, goal: 10, flex: .init(), penalty: -10_000,
                                insertionPenalty: incoming[count - 1].insertionPenalty)
        }
        XCTAssertEqual(forcedBreak(3), -10_000)
        XCTAssertEqual(forcedBreak(4), PageBreakCost.awful)

        var unknown = originals
        unknown[3].reservation = .whole
        var other = originals
        other[3].insertion = NativeFootnoteInsertion(register: 253, box: try XCTUnwrap(originals[3].insertion?.box),
                                                     operations: [:])
        for invalid in [unknown, other] {
            incoming = admitted
            XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: invalid, translating: cuts,
                                                                  boxes: [line], footnotes: &incoming))
            // A failed attempt cannot leave just the first reservations
            // rebased while the rest still point at the previous column.
            XCTAssertEqual(incoming.map(\.insertionPenalty), [0, 0, 0, 0])
            XCTAssertTrue(incoming.allSatisfy { $0.reservation.callerBox == nil })
        }
    }

    func testUnsupportedFollowerPointsToTheNewInsertion() {
        var earlier = migrated(2)
        earlier.reservation = .prefix(afterBox: 2, cut: .init(cut: 1, heightAndDepth: 10, penalty: 0))
        let location = SourcePoint(file: "later.tex", line: 21, column: 8)
        let later = ColumnFootnote(page: BarenPage(widthSP: 50, heightSP: 60), height: 4, depth: 1,
                                   skip: TeXGlue(), limit: 60, writes: [], source: location)
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 1), penalty: 0), cost: 1)
        XCTAssertThrowsError(try request().decide(later, admitted: [earlier], history: history)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point, location)
        }
    }

    func testInsertionAfterAFloatOrAdjustmentCanUseTheInterveningCut() throws {
        var history = PageBreakHistory()
        _ = history.record(PageBreakPoint(cut: PageCut(boxes: 2), penalty: 0), cost: 5)
        var insertion = migrated(1)
        for origin: ColumnFootnote.Origin in [.line, .afterFloat, .afterAdjustment, .vertical] {
            insertion.origin = origin
            XCTAssertEqual(insertion.earlierBreak(afterBox: 2, in: history, for: .insertion) != nil, origin != .line)
            XCTAssertEqual(insertion.earlierBreak(afterBox: 2, in: history, for: .floatPlacement) != nil,
                           origin == .afterFloat || origin == .afterAdjustment)
            XCTAssertNil(insertion.earlierBreak(afterBox: 1, in: history, for: .floatPlacement))
            XCTAssertEqual(insertion.earlierBreak(afterBox: 3, in: history, for: .floatPlacement)?.cut.boxes, 2)
        }
    }

    func testAnInsertionAfterAFloatBecomesALeadingNoteIfItsLineWasShipped() throws {
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2), prefix: PageCut(), nativePrefixDelta: 0)
        let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 28)
        var head = migrated(1)
        head.origin = .afterFloat
        var later = migrated(1)
        let fresh = [head, later]
        head.reservation = .end(afterBox: 2)
        later.reservation = .measured(afterBox: 3)

        // The leading note consumes ten units. With two units of shrink
        // the later note fits exactly at 22 and must split at 23.
        for baseline: Int64 in [22, 23] {
            let next = PageBox(start: PageCut(), baseline: baseline, height: 1, depth: 0,
                               cumulativeFlex: PageFlex(), widthContribution: 1)
            var admitted = fresh
            try metrics.remeasureCarriedNote(from: [head, later], translating: cuts,
                                             boxes: [next], footnotes: &admitted)
            XCTAssertNil(admitted[0].reservation.callerBox)
            XCTAssertTrue(admitted[0].migratedFromLine)
            XCTAssertEqual(admitted[1].reservation.callerBox, 1)
            XCTAssertEqual(admitted[1].splitAfterBox, baseline == 22 ? nil : 1)
            var attached = head
            attached.origin = .line
            XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [attached, later], translating: cuts,
                                                                 boxes: [next], footnotes: &admitted))
        }
    }

    func testAnInsertionAfterAParagraphKeepsItsVerticalPosition() throws {
        var x = migrated(1)
        x.origin = .vertical
        let result = try request().decide(x, admitted: [], history: .init())
        guard case .reserve(.measured(afterBox: 2), 8) = result else {
            return XCTFail("The note follows a real box, even if the source line has ended")
        }
        guard case .reserve(.whole, 8) = try request(boxes: 0).decide(x, admitted: [], history: .init()) else {
            return XCTFail("A head insertion has no caller to translate")
        }
    }

    func testSelectingAPrefixRechecksTheOutputMode() throws {
        var split = migrated(2)
        split.reservation = .prefix(afterBox: 2, cut: .init(cut: 1, heightAndDepth: 10, penalty: 0))
        let point = PageBreakPoint(cut: PageCut(boxes: 2, footnotes: 1), penalty: 0)
        XCTAssertThrowsError(try FootnoteSelection(at: point, notes: [split], allowsWaiting: false))
        XCTAssertNoThrow(try FootnoteSelection(at: point, notes: [split], allowsWaiting: true))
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
