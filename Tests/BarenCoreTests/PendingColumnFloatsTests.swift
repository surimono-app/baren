import XCTest
@testable import BarenCore

private func figure(_ id: Int, spanning: Bool = false, stored: Bool = true, valid: Bool = true,
                    gap: Int64 = 0, options: String = "t", width: Int64 = 100) -> TypesetFloat {
    let point = SourcePoint(file: "figures.tex", line: id, column: 1)
    let quota = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                  topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
    let register = NativeFloatRegister(number: id, placement: 17, tokens: [])
    let placement = FloatPlacement(type: 1, spanning: spanning, options: options, boxWidth: nil, register: register,
                                   topGlue: TeXGlue(), separationGlue: TeXGlue(), bottomGlue: TeXGlue(),
                                   floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(widthSP: gap),
                                   nextColumn: quota, minimumText: 0, minimumTextRatio: 0)
    var page = BarenPage(widthSP: 100, heightSP: 200)
    page.anchors = [PageAnchor(id: "fig-\(id)", xSP: 0, ySP: 0)]
    let box = NativeFloatBox(children: [.mark(.write(id), point)], height: 10,
                             source: point, operations: valid ? [id] : [], register: register)
    return TypesetFloat(material: page, height: 10, placement: placement, noBreak: false,
                        writes: [id], source: point, nativeBox: stored ? box : nil, naturalWidth: width)
}

final class PendingColumnFloatsTests: XCTestCase {
    func testRegisterOrderMatchesDestinationsAndMarginsExcludeWaitingBoxes() throws {
        let pending = PendingColumnFloats(top: [figure(3), figure(1)], bottom: [figure(4)], deferred: [figure(2)])
        XCTAssertTrue(pending.canTransfer)
        XCTAssertNil(pending.transferProblem)
        let all = try pending.nativeQueues()
        let margins = try XCTUnwrap(all.margins)
        XCTAssertEqual(all.inPlacementOrder.flatMap(\.operations), [3, 1, 4, 2])
        XCTAssertEqual(margins.inPlacementOrder.flatMap(\.operations), [3, 1, 4])
        XCTAssertTrue(margins.deferred.isEmpty)
        XCTAssertEqual(all.deferred.flatMap(\.operations), [2])
        XCTAssertEqual(pending.marginDestinations, ["fig-3", "fig-1", "fig-4"])
        XCTAssertEqual(pending.waitingDestinations, ["fig-2"])
        XCTAssertEqual(pending.destinations, ["fig-3", "fig-1", "fig-4", "fig-2"])
    }

    func testCustomRouteExposesOnlyWaitingFloatsAtBottomFill() {
        let empty = PendingColumnFloats(top: [], bottom: [], deferred: [])
        let waiting = PendingColumnFloats(top: [], bottom: [], deferred: [figure(4)])
        let top = PendingColumnFloats(top: [figure(1)], bottom: [], deferred: waiting.deferred)
        let bottom = PendingColumnFloats(top: [], bottom: [figure(2)], deferred: [])
        for fill in [false, true] {
            for pending in [empty, waiting, top, bottom] {
                XCTAssertFalse(NativeColumnRoute.stock.exposesFloats(pending, bottomFill: fill))
                XCTAssertEqual(NativeColumnRoute.helper.exposesFloats(pending, bottomFill: fill), !pending.isEmpty)
            }
            XCTAssertFalse(NativeColumnRoute.custom.exposesFloats(empty, bottomFill: fill))
            XCTAssertFalse(NativeColumnRoute.custom.exposesFloats(top, bottomFill: fill))
            XCTAssertFalse(NativeColumnRoute.custom.exposesFloats(bottom, bottomFill: fill))
            XCTAssertEqual(NativeColumnRoute.custom.exposesFloats(waiting, bottomFill: fill), fill)
        }
    }

    func testEmptyAndDeferredOnlyHaveNoMarginQueue() throws {
        let empty = PendingColumnFloats(top: [], bottom: [], deferred: [])
        XCTAssertTrue(empty.isEmpty)
        XCTAssertFalse(empty.canTransfer)
        XCTAssertNil(try empty.nativeQueues().margins)
        let deferred = PendingColumnFloats(top: [], bottom: [], deferred: [figure(7)])
        XCTAssertFalse(deferred.isEmpty)
        XCTAssertTrue(deferred.canTransfer)
        XCTAssertNil(try deferred.nativeQueues().margins)
    }

    func testMissingOrSpanningBoxesPreventPartialTransfer() {
        for item in [figure(4, stored: false), figure(6, spanning: true)] {
            let pending = PendingColumnFloats(top: [figure(3)], bottom: [], deferred: [item])
            XCTAssertFalse(pending.canTransfer)
            XCTAssertThrowsError(try pending.nativeQueues()) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point, item.source)
            }
        }
        let first = figure(6, valid: false)
        let invalid = PendingColumnFloats(top: [figure(3)], bottom: [first], deferred: [figure(7, valid: false)])
        XCTAssertTrue(invalid.canTransfer)
        XCTAssertEqual(invalid.transferProblem?.point, first.source)
        let top = figure(9, valid: false)
        let allInvalid = PendingColumnFloats(top: [top], bottom: invalid.bottom, deferred: invalid.deferred)
        XCTAssertEqual(allInvalid.transferProblem?.point, top.source)
    }
}

final class PlacedColumnFloatsTests: XCTestCase {
    func testReadyRegistersAndMarginsHaveIndependentLifetimes() {
        var placed = PlacedColumnFloats()
        placed.reset(limits: figure(1).placement.nextColumn)
        placed.reserve(figure(1), at: .top(gap: 3))
        placed.placeInText(figure(3, gap: 4))
        placed.reserve(figure(2, width: 130), at: .bottom(gap: 7))
        XCTAssertEqual(placed.registersForRelease.map(\.number), [3, 1, 2])
        XCTAssertEqual(placed.inTextHeight, 18)
        XCTAssertEqual(placed.topReserve, 13)
        XCTAssertEqual(placed.bottomReserve, 17)
        XCTAssertEqual(placed.reservedHeight, 30)
        XCTAssertEqual(placed.maximumMarginWidth, 130)

        let changes = placed.takeConsumedQuotas()
        XCTAssertEqual([changes.top, changes.bottom, changes.total], [1, 0, 0])
        let sent = placed.takeConsumedQuotas()
        XCTAssertEqual([sent.top, sent.bottom, sent.total], [nil, nil, nil])

        var copy = placed
        copy.clearInText()
        XCTAssertEqual(copy.registersForRelease.map(\.number), [1, 2])
        XCTAssertEqual(copy.inTextHeight, 0)
        XCTAssertFalse(copy.hasInText)
        XCTAssertEqual(placed.takeMargins().flatMap(\.writes), [1, 2])
        XCTAssertFalse(placed.hasMargins)
        XCTAssertEqual(placed.reservedHeight, 0)
        XCTAssertEqual(placed.maximumMarginWidth, 0)
        XCTAssertEqual(placed.registersForRelease.map(\.number), [3])
        XCTAssertEqual(placed.inTextHeight, 18)
        placed.reset(limits: nil)
        XCTAssertTrue(placed.registersForRelease.isEmpty)
        XCTAssertNil(placed.initialQuotas)
    }

    func testColumnResetDropsUnpublishedCountsButHeightChangesKeepThem() {
        var placed = PlacedColumnFloats()
        let box = figure(7)
        var defaults = box.placement.nextColumn
        defaults.topRatio = 32768
        placed.installIfNeeded(defaults)
        placed.placeInText(box)
        placed.setRemaining(.total, to: 0)
        placed.installIfNeeded(defaults)
        XCTAssertEqual(placed.limits?.totalCount, 1)
        placed.updateAfterSpanning(defaults, height: 90)
        XCTAssertEqual(placed.limits?.topLimit, 45)
        XCTAssertEqual(placed.takeConsumedQuotas().total, 2)
        XCTAssertTrue(placed.hasInText)

        placed.reserve(box, at: .bottom(gap: 6))
        placed.reset(limits: defaults)
        let cleared = placed.takeConsumedQuotas()
        XCTAssertEqual([cleared.top, cleared.bottom, cleared.total], [nil, nil, nil])
        XCTAssertFalse(placed.hasMargins)
        XCTAssertFalse(placed.hasInText)
        XCTAssertEqual(placed.reservedHeight, 0)
    }

    func testForcedBottomOnlyRaisesTheSpentBottomQuota() throws {
        let box = figure(6, options: "!b")
        var placed = PlacedColumnFloats()
        placed.reset(limits: box.placement.nextColumn)
        placed.setRemaining(.bottom, to: 0)
        let admission = placed.admission(for: box, available: 100, minimumText: 0, queued: false)
        let slot = try XCTUnwrap(admission.waiting())
        XCTAssertEqual(slot, .bottom(gap: 0))
        placed.reserve(box, at: slot)
        let changes = placed.takeConsumedQuotas()
        XCTAssertEqual([changes.top, changes.bottom, changes.total], [nil, 0, 2])
    }

    func testForcedAdmissionSpendsOnlyTheRaisedSlotsOnce() throws {
        let box = figure(5, options: "!t")
        var placed = PlacedColumnFloats()
        placed.reset(limits: box.placement.nextColumn)
        placed.reserve(figure(1), at: .top(gap: 3))
        _ = placed.takeConsumedQuotas()
        placed.setRemaining(.top, to: 0)
        placed.setRemaining(.total, to: -1)
        XCTAssertNil(placed.admission(for: box, available: 100, minimumText: 0, queued: false).waiting())
        placed.setRemaining(.total, to: 0)
        let admission = placed.admission(for: box, available: 100, minimumText: 0, queued: false)
        let slot = try XCTUnwrap(admission.waiting())
        XCTAssertEqual(slot, .top(gap: 0))
        placed.reserve(box, at: slot)
        let changes = placed.takeConsumedQuotas()
        XCTAssertEqual([changes.top, changes.bottom, changes.total], [0, nil, 0])
        XCTAssertEqual(placed.limits?.totalCount, 2)
    }
}
