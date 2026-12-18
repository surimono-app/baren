import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphMigrationsTests: XCTestCase {
    private let point = SourcePoint(file: "adjust.tex", line: 3, column: 4)
    private let mark = ColumnMark.tex(TeXPageMark(number: 1, tokens: []))

    private func marker(_ id: Int) -> ParagraphWord {
        var word = ParagraphWord()
        word.fragments = [Fragment(verticalAdjustment: id, text: "", source: point, link: nil,
                                   size: 655_360, width: 0)]
        return word
    }

    private var note: ColumnFootnote {
        ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 4, depth: 2,
                       skip: TeXGlue(), limit: 100, writes: [], source: point)
    }

    func testAdjustmentsAndMarksTravelInEncounterOrderAndDetachOnce() throws {
        var state = OuterParagraphAdjustments()
        try state.register(5, [.penalty(-10_005)], at: point)
        try state.register(7, [], at: point)
        XCTAssertThrowsError(try state.register(7, [], at: point))
        XCTAssertFalse(state.captureIfNeeded(mark, at: point))
        try state.beginParagraph([marker(5), marker(7)], packing: false, scope: .full)
        XCTAssertTrue(state.captureIfNeeded(mark, at: point))
        try state.capture(5, at: point)
        XCTAssertTrue(state.captureIfNeeded(mark, at: point))
        let line = state.takeLine()
        XCTAssertEqual(line.count, 3)
        guard line.count == 3, case .mark = line[0], case .adjustment(5, _) = line[1],
              case .mark = line[2] else { return XCTFail("The forced break must separate the marks") }
        XCTAssertTrue(state.takeLine().isEmpty)
        let material = try state.takeMaterial(5, at: point)
        guard case .penalty(-10_005)? = material.first else { return XCTFail("Expected the original penalty") }
        XCTAssertThrowsError(try state.takeMaterial(5, at: point))
        try state.capture(7, at: point)
        XCTAssertEqual(state.takeLine().count, 1)
        XCTAssertTrue(try state.takeMaterial(7, at: point).isEmpty)
        state.endParagraph()
        XCTAssertFalse(state.captureIfNeeded(mark, at: point))
    }

    func testOnlyARegisteredOuterMarkerActivatesTheParagraph() throws {
        var state = OuterParagraphAdjustments()
        try state.register(5, [], at: point)
        for (word, packing) in [(marker(5), true), (marker(6), false)] {
            try state.beginParagraph([word], packing: packing, scope: .unavailable)
            XCTAssertFalse(state.captureIfNeeded(mark, at: point))
            XCTAssertThrowsError(try state.capture(5, at: point))
            state.endParagraph()
        }
        XCTAssertThrowsError(try state.beginParagraph([marker(5)], packing: false, scope: .unavailable))
        var mixed = marker(5)
        mixed.fragments.append(Fragment(mark: .footnote(note), text: "", source: point, link: nil,
                                        size: 655_360, width: 0))
        XCTAssertThrowsError(try state.beginParagraph([mixed], packing: false, scope: .full))
        try state.beginParagraph([marker(5)], packing: false, scope: .full)
        XCTAssertThrowsError(try state.capture(6, at: point))
        try state.capture(5, at: point)
        state.endParagraph()
        XCTAssertTrue(state.takeLine().isEmpty)
    }

    func testRestrictedScopesAcceptOnlySpacingAndTheCompleteStarredForm() {
        let scope = OuterParagraphAdjustments.Scope.spacingOnly
        let rule = OuterAdjustmentNode.zeroHeightRule(7)
        let guardPenalty = OuterAdjustmentNode.penalty(10_000)
        let skip = OuterAdjustmentNode.glue(TeXGlue(widthSP: 17))
        let end = OuterAdjustmentNode.glue(TeXGlue())
        XCTAssertTrue(scope.accepts([skip, end]))
        XCTAssertTrue(scope.accepts([rule, guardPenalty, skip, end]))
        XCTAssertFalse(scope.accepts([rule, .penalty(-10_000), skip, end]))
        XCTAssertFalse(scope.accepts([rule, guardPenalty, skip, skip]))
        XCTAssertFalse(scope.accepts([rule, guardPenalty, skip]))
        XCTAssertFalse(scope.accepts([skip, .penalty(0)]))
        XCTAssertFalse(scope.accepts([.kern(0)]))
        XCTAssertFalse(scope.accepts([skip, .kern(1)]))
        XCTAssertFalse(scope.accepts([]))
    }

    func testSpacingScopeChecksTheCurrentParagraphAndRejectsMixedMaterial() throws {
        var state = OuterParagraphAdjustments()
        try state.register(1, [.glue(TeXGlue()), .penalty(0)], at: point)
        try state.register(2, [.glue(TeXGlue(widthSP: 7)), .glue(TeXGlue())], at: point)
        XCTAssertThrowsError(try state.beginParagraph([marker(1)], packing: false, scope: .spacingOnly))
        XCTAssertThrowsError(try state.beginParagraph([marker(2)], packing: false, scope: .unavailable))
        var mixed = marker(2)
        mixed.fragments.append(Fragment(mark: .footnote(note), text: "", source: point, link: nil,
                                        size: 655_360, width: 0))
        try state.beginParagraph([mixed], packing: false, scope: .spacingOnly)
        state.captureLineEventIfNeeded()
        XCTAssertTrue(state.hasLineEvents)
        state.endParagraph()
        XCTAssertFalse(state.hasLineEvents)
        try state.beginParagraph([marker(2)], packing: false, scope: .spacingOnly)
        try state.capture(2, at: point)
        XCTAssertEqual(state.takeLine().count, 1)
        state.endParagraph()
    }

    private func figure(registered: Bool = false) -> TypesetFloat {
        let quota = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                      topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
        let register = registered ? NativeFloatRegister(number: 253, placement: 17, tokens: []) : nil
        let placement = FloatPlacement(type: 1, spanning: false, options: "t", boxWidth: nil, register: register,
                                       pageSkips: .init(),
                                       floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(),
                                       nextColumn: quota, minimumText: 0, minimumTextRatio: 0)
        return TypesetFloat(material: note.page, height: 10, placement: placement, noBreak: false,
                            writes: [], source: point, naturalWidth: 100)
    }

    func testSpacingPairsOnlyInsertionsAndDoesNotAdvanceOnMarks() throws {
        let first = PaintedLineMigrations.Event(mark: .footnote(note), marksBefore: 1)
        let second = PaintedLineMigrations.Event(mark: .float(figure()), marksBefore: 2)
        let third = PaintedLineMigrations.Event(mark: .footnote(note), marksBefore: 3)
        var cursor = AdjustedLineMigrations(
            markers: [.mark(mark, point), .lineEvent, .adjustment(5, point), .lineEvent,
                      .mark(mark, point), .adjustment(7, point), .lineEvent],
            insertions: [first, second, third])
        guard case .mark? = try cursor.next(),
              case .insertion(let a, .beforeAdjustment)? = try cursor.next(),
              case .adjustment(5, _)? = try cursor.next(),
              case .insertion(let b, .afterAdjustment)? = try cursor.next(),
              case .mark? = try cursor.next(),
              case .adjustment(7, _)? = try cursor.next(),
              case .insertion(let c, .afterAdjustment)? = try cursor.next() else {
            return XCTFail("Spacing, marks and insertions must retain source order")
        }
        XCTAssertEqual([a.marksBefore, b.marksBefore, c.marksBefore], [1, 2, 3])
        XCTAssertNil(try cursor.next())
    }

    func testAdjustedLineRejectsUnpairedMarkersAndInsertionsWhenReached() throws {
        let event = PaintedLineMigrations.Event(mark: .footnote(note), marksBefore: 0)
        var missing = AdjustedLineMigrations(markers: [.adjustment(2, point), .lineEvent], insertions: [])
        guard case .adjustment(2, _)? = try missing.next() else { return XCTFail("Lost earlier adjustment") }
        XCTAssertThrowsError(try missing.next()) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Missing insertion on adjusted line")
        }

        var extra = AdjustedLineMigrations(markers: [.lineEvent, .mark(mark, point)], insertions: [event, event])
        guard case .insertion? = try extra.next() else { return XCTFail("Lost first insertion") }
        guard case .mark? = try extra.next() else { return XCTFail("Lost trailing mark") }
        XCTAssertThrowsError(try extra.next()) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Extra insertion on adjusted line")
        }
    }

    func testDeliveryFreezesMarkCountsAndKeepsPendingFloatVisibility() throws {
        var line = PaintedLineMigrations()
        line.beginLine()
        line.append(.footnote(note), marksBefore: 2)
        line.append(.float(figure()), marksBefore: 2)
        line.append(.pageMark(mark), marksBefore: 2)
        line.append(.float(figure(registered: true)), marksBefore: 3)
        line.append(.footnote(note), marksBefore: 3)
        let native = line.nativeMarks
        XCTAssertEqual(native.map(PaintedLineMigrations.travelsWithNativeLine), [true, false, true, false, false])
        line.endLine()

        let delivery = try line.takeLine(markCount: 3)
        XCTAssertTrue(line.events.isEmpty)
        XCTAssertTrue(line.hasFloats)
        XCTAssertThrowsError(try line.takeLine(markCount: 0))
        XCTAssertTrue(line.hasFloats)
        XCTAssertEqual(delivery.laterMarks(than: delivery.events[1]), 1)
        XCTAssertEqual(delivery.laterMarks(than: delivery.events[3]), 0)
        XCTAssertEqual(delivery.finalFloat, .stock)
        line.beginFloatPlacement()
        XCTAssertFalse(line.hasFloats)
        guard case let .footnote(early) = delivery.events.first?.mark,
              case let .footnote(late) = delivery.events.last?.mark else {
            return XCTFail("Lost an insertion while detaching the line")
        }
        XCTAssertEqual(early.origin, .line)
        XCTAssertEqual(late.origin, .afterFloat)
        try line.finishDelivery()
        // A later line starts with its own mark boundary and origin.
        line.beginLine()
        line.append(.footnote(note), marksBefore: 0)
        XCTAssertEqual(line.nativeMarks.map(PaintedLineMigrations.travelsWithNativeLine), [true])
        line.endLine()
        XCTAssertEqual(try line.takeLine(markCount: 0).finalFloat, .noFloat)
        try line.finishDelivery()
        XCTAssertEqual(delivery.events.count, 5)
    }

    func testASecondCaptureDuringDeliveryCannotLeakIntoTheNextLine() throws {
        var line = PaintedLineMigrations()
        line.beginLine()
        line.append(.float(figure(registered: true)), marksBefore: 0)
        line.endLine()
        let delivery = try line.takeLine(markCount: 0)
        line.append(.footnote(note), marksBefore: 0)
        line.beginFloatPlacement()
        XCTAssertThrowsError(try line.finishDelivery())
        XCTAssertThrowsError(try line.takeLine(markCount: 0))
        XCTAssertEqual(delivery.events.count, 1)
        XCTAssertEqual(line.events.count, 1)
    }

    func testPendingFloatKeepsItsMarkOffsetAndExcludesAdjustments() throws {
        let box = figure()
        var captured = PaintedLineMigrations()
        captured.beginLine()
        captured.append(.float(box), marksBefore: 2)
        captured.append(.pageMark(mark), marksBefore: 2)
        captured.append(.footnote(note), marksBefore: 3)
        captured.endLine()
        XCTAssertTrue(captured.hasFloats)
        XCTAssertEqual(captured.events.map(\.marksBefore), [2, 2, 3])

        XCTAssertEqual(try captured.takeLine(markCount: 3).finalFloat, .registerless)
        captured.beginFloatPlacement()
        try captured.finishDelivery()
        var state = OuterParagraphAdjustments()
        try state.register(1, [], at: point)
        var word = marker(1)
        word.fragments.append(Fragment(mark: .float(box), text: "", source: point, link: nil, size: 655_360, width: 0))
        XCTAssertThrowsError(try state.beginParagraph([word], packing: false, scope: .full))
    }

    func testNativeLineExcludesEarlierFootnotesVerticalMarksAndWrites() {
        var state = PaintedLineMigrations()
        state.append(.pageMark(mark), marksBefore: 0)
        state.append(.footnote(note), marksBefore: 1)
        state.beginLine()
        state.append(.pageMark(mark), marksBefore: 1)
        state.append(.write(42), marksBefore: 2)
        state.append(.footnote(note), marksBefore: 2)
        XCTAssertEqual(state.events.map(\.marksBefore), [1, 1, 2])
        let captured = state.nativeMarks
        guard captured.count == 2, case .pageMark = captured[0], case .footnote = captured[1] else {
            return XCTFail("Expected just the mark and footnote on this line")
        }
        state.endLine()
        XCTAssertTrue(state.nativeMarks.isEmpty)
        XCTAssertEqual(state.events.count, 3)
    }
}
