import BarenParagraph
import XCTest
@testable import BarenCore

final class PageBreakHistoryTests: XCTestCase {
    private func point(_ count: Int, penalty: Int64 = 0, notes: Int = 0, glue: Bool = false) -> PageBreakPoint {
        PageBreakPoint(cut: PageCut(boxes: count, footnotes: notes), penalty: penalty, atGlue: glue)
    }

    private func box(_ baseline: Int64, depth: Int64 = 0) -> PageBox {
        PageBox(start: PageCut(), baseline: baseline, height: 1, depth: depth,
                cumulativeFlex: PageFlex(fil: 1), widthContribution: 1)
    }

    func testClearPrefixMatchesTheOrdinaryVerticalSplitAtZero() throws {
        let source = SourcePoint(file: "main.tex", line: 1, column: 1)
        for width: Int64 in [-1, 0, 1, 655_360] {
            for shrink: Int64 in [0, 1, 655_359, 655_360, 655_361] {
                let top = TeXGlue(widthSP: width, stretch: .init(amountSP: 42, order: 2),
                                  shrink: .init(amountSP: shrink))
                let nodes: [PackedVerticalNode] = [.deferredIO(1, savesPosition: false, source),
                                                   .glue(top), .box(.emptyVerticalBox(id: 2))]
                let cut = try VerticalBreak.select(nodes, target: 0, maxDepth: 327_680)
                let returned = try ClearPagePrefix(retaining: top)
                XCTAssertEqual(returned == nil ? 1 : nodes.count, cut.cut)
                if let returned {
                    XCTAssertEqual(returned.topSkip.widthSP, width)
                    XCTAssertEqual(returned.flex.shrink, shrink)
                    XCTAssertEqual(returned.flex.fill, 42)
                }
            }
        }
    }

    func testOnlyAGenuineInsertionClearCanSynthesizeAnOuterBox() {
        let glue = TeXGlue(widthSP: 10)
        var clear = point(0, penalty: -10_001, notes: 1)
        XCTAssertNil(clear.insertionTopSkip)
        clear.fill = .clearInsertions(topSkip: glue)
        XCTAssertEqual(clear.insertionTopSkip?.widthSP, 10)
        XCTAssertEqual(clear.selectedBoxCount, 1)
        XCTAssertEqual(clear.cut.boxes, 0)
        for var invalid in [point(1, penalty: -10_001, notes: 1), point(0, penalty: -10_001),
                            point(0, penalty: -10_000, notes: 1), point(0, penalty: -10_001, notes: 1, glue: true)] {
            invalid.fill = .clearInsertions(topSkip: glue)
            XCTAssertNil(invalid.insertionTopSkip)
            XCTAssertEqual(invalid.selectedBoxCount, invalid.cut.boxes)
        }
    }

    func testNewpageKeepsARealZeroSkipWhenThePreviousDepthIsPositive() {
        XCTAssertNil(ColumnFill.newPage(previousDepth: 0, maxDepth: 1).depthSkip)
        XCTAssertNil(ColumnFill.newPage(previousDepth: -1, maxDepth: 5).depthSkip)
        XCTAssertEqual(ColumnFill.newPage(previousDepth: 1, maxDepth: 0).depthSkip, 0)
        XCTAssertEqual(ColumnFill.newPage(previousDepth: 8, maxDepth: 3).depthSkip, -3)
        XCTAssertEqual(ColumnFill.newPage(previousDepth: 2, maxDepth: 5).depthSkip, -2)
        XCTAssertEqual(ColumnFill.newPage(previousDepth: 2, maxDepth: -1).depthSkip, 1)
    }

    func testReturnedCutsKeepTheDifferenceBetweenHeldAndAbsorbedZeroDepth() {
        var history = PageBreakHistory()
        let boxes = [box(100, depth: 8), box(140, depth: 3)]
        _ = history.record(point(1, glue: true), cost: 2)
        var afterGlue = point(1)
        afterGlue.absorbedDepth = 0
        _ = history.record(afterGlue, cost: 2)
        var forced = point(2)
        forced.fill = ColumnFill.newPage(previousDepth: 3, maxDepth: 2)
        forced.absorbedDepth = 0
        _ = history.record(forced, cost: 2)

        history.remeasureAfterFloat(boxes: boxes, maxDepth: 5)
        XCTAssertEqual(history.suffix(after: PageCut()).map(\.contributedDepth), [0, 5, 1])
        history.remeasureAfterFloat(boxes: boxes, maxDepth: 0)
        XCTAssertEqual(history.suffix(after: PageCut()).map(\.contributedDepth), [0, 0, -2])
    }

    func testLaterTieWinsButOverflowCanSelectAnEarlierCutAndTrackTheTrigger() throws {
        var history = PageBreakHistory()
        XCTAssertFalse(history.bestIsLatest)
        XCTAssertFalse(history.record(point(1), cost: 10))
        XCTAssertFalse(history.record(point(2, glue: true), cost: 10))
        XCTAssertTrue(history.bestIsLatest)
        XCTAssertEqual(history.best?.cut.boxes, 2)
        XCTAssertEqual(history.best?.outputPenalty, 10_000)
        XCTAssertEqual(point(2).outputPenalty, 0)
        XCTAssertTrue(history.record(point(3), cost: PageBreakCost.awful))
        XCTAssertFalse(history.bestIsLatest)
        let selected = try XCTUnwrap(history.best)
        XCTAssertEqual(selected.cut.boxes, 2)
        let origin = try history.trackTailPenalty()
        XCTAssertFalse(history.record(point(4), cost: 15))
        let suffix = history.suffix(after: selected.cut)
        XCTAssertEqual(suffix.map { $0.cut.boxes }, [3, 4])
        XCTAssertTrue(suffix.first?.penaltyOrigin === origin)
        XCTAssertNil(suffix.last?.penaltyOrigin)
        history.reset()
        XCTAssertNil(history.best)
        XCTAssertFalse(history.bestIsLatest)
        XCTAssertThrowsError(try history.trackTailPenalty())
        XCTAssertTrue(history.record(point(1, penalty: -10_000), cost: -10_000))
        XCTAssertTrue(history.bestIsLatest)
    }

    func testReplayFreezesTheFirstSelectionButKeepsTheEntireSuffix() throws {
        var history = PageBreakHistory()
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2, runs: 2, rules: 3, painted: 5, anchors: 2,
                                                   writes: 1, marks: 1, footnotes: 1, nativeLines: 1, nativeNodes: 5),
                                      prefix: PageCut(runs: 1, rules: 2, painted: 3, anchors: 1, writes: 1, marks: 2),
                                      nativePrefixDelta: -1)
        let metrics = PageBreakMetrics(goal: 100, origin: 0, maxDepth: 6, shrinkAdjustment: 0, footnoteReserve: 0)
        let boxes = [box(30), box(99, depth: 3), box(120)]
        let a = PageBreakPoint(cut: PageCut(boxes: 3, runs: 8, rules: 4, painted: 12, anchors: 4,
                                             writes: 2, marks: 3, footnotes: 1, nativeLines: 2, nativeNodes: 8), penalty: 0, atGlue: true)
        var b = a
        b.cut.boxes += 1
        b.atGlue = false
        b.absorbedDepth = 3
        b.penaltyOrigin = PageBreakPoint.PenaltyOrigin()
        var last = b.cut
        last.boxes += 1
        // A negative skip at the final forced break makes it fit again.
        let c = PageBreakPoint(cut: last, penalty: -10_000, trailingWidth: -25)
        let output = try XCTUnwrap(history.replay([a, b, c], translating: cuts,
                                                  using: metrics, boxes: boxes, footnotes: []))
        let selected = output.selected.cut
        XCTAssertEqual(selected.boxes, 1)
        XCTAssertEqual(selected.runs, 7)
        XCTAssertEqual(selected.rules, 3)
        XCTAssertEqual(selected.painted, 10)
        XCTAssertEqual(selected.anchors, 3)
        XCTAssertEqual(selected.footnotes, 0)
        XCTAssertEqual(selected.writes, 2)
        XCTAssertEqual(selected.marks, 4)
        XCTAssertEqual(selected.nativeLines, 1)
        XCTAssertEqual(selected.nativeNodes, 2)
        XCTAssertEqual(output.observed.cut.boxes, 2)
        XCTAssertEqual(output.observed.contributedDepth, 3)
        XCTAssertTrue(output.observed.penaltyOrigin === b.penaltyOrigin)
        XCTAssertEqual(history.best?.cut.boxes, 3)
        XCTAssertEqual(history.suffix(after: selected).map { $0.cut.boxes }, [2, 3])
    }

    func testReplayKeepsANontriggeringPointAndEarlierLeadingBreak() throws {
        var history = PageBreakHistory()
        let cuts = PageCutTranslation(cut: PageCut(boxes: 1), prefix: PageCut(), nativePrefixDelta: 0)
        let metrics = PageBreakMetrics(goal: 100, origin: 0, maxDepth: 6, shrinkAdjustment: 0, footnoteReserve: 0)
        _ = history.record(point(0, glue: true), cost: 0)
        XCTAssertNil(history.replay([point(2, penalty: 10)], translating: cuts,
                                    using: metrics, boxes: [box(20)], footnotes: []))
        XCTAssertEqual(history.best?.cut.boxes, 0)
        XCTAssertEqual(history.suffix(after: PageCut()).first?.penalty, 10)
        let output = try XCTUnwrap(history.replay([point(3)], translating: cuts,
                                                  using: metrics, boxes: [box(20), box(101)], footnotes: []))
        XCTAssertEqual(output.selected.cut.boxes, 0)
        XCTAssertEqual(output.observed.cut.boxes, 2)
    }

    func testCarriedNoteReconsidersItsCallerBeforeReplayingTheCuts() throws {
        var note = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 4, depth: 1,
                                  skip: TeXGlue(shrink: .init(amountSP: 2)), limit: 100, writes: [],
                                  source: SourcePoint(file: "test.tex", line: 1, column: 1))
        note.reservation = .end(afterBox: 3)
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2), prefix: PageCut(), nativePrefixDelta: 0)
        let metrics = PageBreakMetrics(goal: 90, origin: 5, maxDepth: 2, shrinkAdjustment: 1, footnoteReserve: 5)
        var admitted = [note]
        // Total height through the caller is 94. One unit of overflow remains.
        let lines = [box(95, depth: 4), box(109)]
        try metrics.remeasureCarriedNote(from: [note], translating: cuts, boxes: lines, footnotes: &admitted)
        XCTAssertEqual(admitted[0].splitAfterBox, 1)
        note.reservation = .prefix(afterBox: 3, cut: VerticalBreak(cut: 1, heightAndDepth: 2, penalty: 1))
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [note], translating: cuts,
                                                              boxes: lines, footnotes: &admitted))
        XCTAssertEqual(admitted[0].splitAfterBox, 1)
        // A tentative split is no longer needed if the whole note now fits.
        try metrics.remeasureCarriedNote(from: [note], translating: cuts,
                                         boxes: [box(94, depth: 4)], footnotes: &admitted)
        XCTAssertNil(admitted[0].splitAfterBox)
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [note], translating: cuts,
                                                              boxes: [], footnotes: &admitted))
        admitted = [note]
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [note], translating: cuts,
                                                              boxes: [box(20)], footnotes: &admitted))
        XCTAssertEqual(admitted[0].reservedHeight, 2)
        admitted.append(note)
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [note], translating: cuts,
                                                              boxes: [box(20)], footnotes: &admitted))
    }

    func testEarlierFootnoteStaysChargedWhenRemeasuringALaterCaller() throws {
        let first = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 6, depth: 0,
                                   skip: TeXGlue(widthSP: 4), limit: 100, writes: [],
                                   source: SourcePoint(file: "test.tex", line: 2, column: 1))
        var later = first
        later.reservation = .end(afterBox: 4)
        let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 16)
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2), prefix: PageCut(), nativePrefixDelta: 0)
        var incoming = [first, first]
        try metrics.remeasureCarriedNote(from: [first, later], translating: cuts,
                                         boxes: [box(8), box(21)], footnotes: &incoming)
        XCTAssertNil(incoming[0].splitAfterBox)
        XCTAssertEqual(incoming[1].splitAfterBox, 2)
        XCTAssertEqual(incoming[1].insertionPenalty, -10_000)
    }

    func testMovedNotesUseTheirOwnCallersWhenTheEarlierLineAlsoMoved() throws {
        var x = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 6, depth: 0,
                               skip: TeXGlue(widthSP: 4), limit: 100, writes: [],
                               source: SourcePoint(file: "test.tex", line: 3, column: 1))
        let admitted = [x, x]
        x.reservation = .measured(afterBox: 3)
        var y = x
        y.reservation = .end(afterBox: 4)
        let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 16)
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2), prefix: PageCut(), nativePrefixDelta: 0)
        var incoming = admitted
        try metrics.remeasureCarriedNote(from: [x, y], translating: cuts,
                                         boxes: [box(17), box(21)], footnotes: &incoming)
        guard case .measured(afterBox: 1) = incoming[0].reservation else {
            return XCTFail("A future carry still needs the first caller")
        }
        XCTAssertEqual(incoming[1].splitAfterBox, 2)
        incoming = admitted
        // A taller topskip can also make X overflow. Splitting X here
        // would require deferring Y, not pretending that X still fits.
        XCTAssertThrowsError(try metrics.remeasureCarriedNote(from: [x, y], translating: cuts,
                                                              boxes: [box(27), box(30)], footnotes: &incoming))
    }

    func testSpaceAndShrinkAfterTheLastBoxTravelWithAVerticalInsertion() throws {
        var x = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 6, depth: 0,
                               skip: TeXGlue(widthSP: 4), limit: 100, writes: [],
                               source: SourcePoint(file: "test.tex", line: 3, column: 1))
        let full = x
        x.reservation = .end(afterBox: 3)
        let cuts = PageCutTranslation(cut: PageCut(boxes: 2), prefix: PageCut(), nativePrefixDelta: 0)
        let metrics = PageBreakMetrics(goal: 20, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 10)
        for shrink: Int64 in [1, 2] {
            x.callerSpacing = (3, shrink)
            var incoming = [full]
            try metrics.remeasureCarriedNote(from: [x], translating: cuts, boxes: [box(19)], footnotes: &incoming)
            XCTAssertEqual(incoming.first?.splitAfterBox, shrink == 2 ? nil : 1)
        }
    }

    func testHeldInsertionCostCanDisqualifyEvenAForcedCut() {
        for penalty: Int64 in [0, -10_000] {
            XCTAssertEqual(PageBreakCost.score(total: 80, goal: 80, flex: .init(), penalty: penalty,
                                               insertionPenalty: 9_999), penalty == 0 ? 9_999 : penalty)
            XCTAssertEqual(PageBreakCost.score(total: 80, goal: 80, flex: .init(), penalty: penalty,
                                               insertionPenalty: 10_000), PageBreakCost.awful)
        }
    }

    func testForcedCutsFitThroughTheLastAvailableUnitOfShrink() {
        let flex = PageFlex(shrink: 4)
        for penalty: Int64 in [-10_000, -10_018] {
            XCTAssertEqual(PageBreakCost.score(total: 84, goal: 80, flex: flex, penalty: penalty), penalty)
            XCTAssertEqual(PageBreakCost.score(total: 85, goal: 80, flex: flex, penalty: penalty), PageBreakCost.awful)
        }
    }

    func testInitialOverflowSelectsTheTrigger() {
        var history = PageBreakHistory()
        XCTAssertTrue(history.record(point(1), cost: PageBreakCost.awful))
        XCTAssertEqual(history.best?.cut.boxes, 1)
        XCTAssertTrue(history.bestIsLatest)
    }

    func testLeadingWritesDoNotChangeBareTopskipOrCompetingCuts() throws {
        var history = PageBreakHistory()
        XCTAssertFalse(history.record(point(0, glue: true), cost: 1))
        history.includeLeadingMaterial(in: PageCut(writes: 1))
        XCTAssertEqual(history.best?.cut.writes, 0)
        XCTAssertFalse(history.hasLeadingInsertion)

        try history.recordLeadingFootnote(point(0, notes: 1, glue: true), cost: 1)
        XCTAssertTrue(history.hasLeadingInsertion)
        XCTAssertFalse(history.record(point(1, notes: 1), cost: 2))
        XCTAssertFalse(history.hasLeadingInsertion)
        history.includeLeadingMaterial(in: PageCut(writes: 2, footnotes: 1))
        XCTAssertEqual(history.best?.cut.writes, 0)
    }

    func testRescoreAfterChangingColumnGoalReconsidersEveryCutInOrder() {
        var history = PageBreakHistory()
        let boxes = [box(12), box(19, depth: 5)]
        func metrics(_ goal: Int64) -> PageBreakMetrics {
            PageBreakMetrics(goal: goal, origin: 2, maxDepth: 3, shrinkAdjustment: 0, footnoteReserve: 0)
        }
        XCTAssertFalse(history.record(point(1), cost: 0))
        XCTAssertFalse(history.record(point(2), cost: 0))
        XCTAssertEqual(history.best?.cut.boxes, 2)
        XCTAssertEqual(metrics(18).total(at: boxes[1]), 19)
        history.rescore(using: metrics(18), boxes: boxes, footnotes: [])
        XCTAssertEqual(history.best?.cut.boxes, 1)
        XCTAssertEqual(history.interiorBreak(before: 2)?.cut.boxes, 1)
        XCTAssertNil(history.interiorBreak(before: 1))
        history.rescore(using: metrics(19), boxes: boxes, footnotes: [])
        XCTAssertEqual(history.best?.cut.boxes, 2)
        history.rescore(using: metrics(1), boxes: boxes, footnotes: [])
        XCTAssertEqual(history.interiorBreak(before: 3)?.cut.boxes, 2)
        XCTAssertNil(history.finiteInteriorBreak(before: 3, footnotes: 0))
    }

    func testLeadingInsertionReplacesTopskipWithoutCreatingAnotherCut() throws {
        var history = PageBreakHistory()
        try history.recordLeadingFootnote(point(0, notes: 1, glue: true), cost: 5)
        try history.recordLeadingFootnote(point(0, notes: 2, glue: true), cost: 20)
        history.includeLeadingMaterial(in: PageCut(writes: 1, marks: 2, footnotes: 2))
        XCTAssertTrue(history.hasLeadingInsertion)
        XCTAssertEqual(history.best?.cut.footnotes, 2)
        XCTAssertEqual(history.best?.cut.writes, 1)
        XCTAssertNil(history.interiorBreak(before: 1))
        XCTAssertFalse(history.record(point(1, notes: 2), cost: 15))
        XCTAssertThrowsError(try history.recordLeadingFootnote(point(0, glue: true), cost: 0))
        XCTAssertNil(history.finiteInteriorBreak(before: 2, footnotes: 1))
        XCTAssertEqual(history.finiteInteriorBreak(before: 2, footnotes: 2)?.cut.boxes, 1)
    }

    func testOnlyNotesAboveTheCutContributeToItsGoalAndElasticity() {
        let note = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 4, depth: 2,
                                  skip: TeXGlue(widthSP: 3, shrink: .init(amountSP: 2)), limit: 100, writes: [],
                                  source: SourcePoint(file: "test.tex", line: 1, column: 1))
        let notes = [note, note]
        XCTAssertEqual(PageBreakMetrics.reservedByNotes(notes[...]), 15)
        let metrics = PageBreakMetrics(goal: 85, origin: 0, maxDepth: 2, shrinkAdjustment: 0, footnoteReserve: 15)
        let boxes = [box(93)]
        XCTAssertEqual(metrics.score(point(1), boxes: boxes, footnotes: notes), 0)
        XCTAssertEqual(metrics.score(point(1, notes: 1), boxes: boxes, footnotes: notes), 100)
        XCTAssertEqual(metrics.score(point(1, notes: 2), boxes: boxes, footnotes: notes), PageBreakCost.awful)
        XCTAssertEqual(metrics.score(point(1, notes: 2), boxes: [box(87)], footnotes: notes), 100)
        var split = note
        split.reservation = .prefix(afterBox: 1, cut: VerticalBreak(cut: 1, heightAndDepth: 6, penalty: 17))
        XCTAssertEqual(metrics.score(point(1, notes: 2), boxes: [box(87)], footnotes: [note, split]), 117)
    }

    func testLeadingCutUsesItsOwnWidthAndTheFirstInsertionsStretch() {
        let metrics = PageBreakMetrics(goal: 42, origin: 10, maxDepth: 3, shrinkAdjustment: 0, footnoteReserve: 9)
        var cut = point(0, notes: 1)
        cut.trailingWidth = 40
        for order in 0...3 {
            let note = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 4, depth: 2,
                                      skip: TeXGlue(widthSP: 3, stretch: .init(amountSP: 2, order: order)),
                                      limit: 100, writes: [], source: SourcePoint(file: "test.tex", line: 1, column: 1))
            XCTAssertEqual(metrics.score(cut, boxes: [], footnotes: [note]), order == 0 ? 100 : 0)
        }
    }
}
