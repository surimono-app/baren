import XCTest
@testable import BarenCore

final class PendingColumnFloatsTests: XCTestCase {
    private func figure(_ id: Int, spanning: Bool = false, stored: Bool = true, valid: Bool = true) -> TypesetFloat {
        let point = SourcePoint(file: "figures.tex", line: id, column: 1)
        let quota = FloatColumnLimits(topCount: 2, bottomCount: 1, totalCount: 3,
                                      topLimit: 0, bottomLimit: 0, floatPageMinimum: 0)
        let register = NativeFloatRegister(number: id, placement: 17, tokens: [])
        let placement = FloatPlacement(type: 1, spanning: spanning, options: "t", boxWidth: nil, register: register,
                                       topGlue: TeXGlue(), separationGlue: TeXGlue(), bottomGlue: TeXGlue(),
                                       floatSep: TeXGlue(), textSep: TeXGlue(), inTextSep: TeXGlue(),
                                       nextColumn: quota, minimumText: 0, minimumTextRatio: 0)
        var page = BarenPage(widthSP: 100, heightSP: 200)
        page.anchors = [PageAnchor(id: "fig-\(id)", xSP: 0, ySP: 0)]
        let box = NativeFloatBox(children: [.mark(.write(id), point)], height: 10,
                                 source: point, operations: valid ? [id] : [], register: register)
        return TypesetFloat(material: page, height: 10, placement: placement, noBreak: false,
                            writes: [id], source: point, nativeBox: stored ? box : nil, naturalWidth: 100)
    }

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
