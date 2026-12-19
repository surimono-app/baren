import XCTest
@testable import BarenCore

final class FloatPagePlanTests: XCTestCase {
    private func box(_ id: Int, type: Int64 = 1, height: Int64 = 10, spanning: Bool = false,
                     options: String = "p", skips: FloatPageSkips = .init()) -> TypesetFloat {
        let point = SourcePoint(file: "page.tex", line: id, column: 1)
        let limits = FloatColumnLimits(topCount: 0, bottomCount: 0, totalCount: 0,
                                       topLimit: 0, bottomLimit: 0, floatPageMinimum: 20)
        let register = NativeFloatRegister(number: id, placement: 24, tokens: [])
        let placement = FloatPlacement(type: type, spanning: spanning, options: options, boxWidth: nil,
                                       register: register, pageSkips: skips, floatSep: .init(), textSep: .init(),
                                       inTextSep: .init(), nextColumn: limits, minimumText: 0, minimumTextRatio: 0)
        var page = BarenPage(widthSP: 50, heightSP: height)
        page.anchors = [PageAnchor(id: "box-\(id)", xSP: 0, ySP: 0)]
        return TypesetFloat(material: page, height: height, placement: placement, noBreak: false,
                            writes: [id], source: point, naturalWidth: 50)
    }

    func testRejectionBlocksOnlyItsClassAndRemovalKeepsTheRestInOrder() throws {
        var queue = [box(1, options: "t"), box(2), box(3, type: 2), box(4, type: 4)]
        let plan = try XCTUnwrap(FloatPagePlan.select(from: queue, spanning: false, forced: false,
                                                      height: 20, minimum: 19, glues: [:]))
        XCTAssertEqual(plan.indices, [2, 3])
        XCTAssertEqual(plan.registers.map(\.number), [3, 4])
        plan.removeSelected(from: &queue)
        XCTAssertEqual(queue.flatMap(\.writes), [1, 2])
    }

    func testUnsuccessfulTrialDoesNotBlockTheNextStartingClass() {
        let queue = [box(1, height: 7), box(2, type: 2, height: 14),
                     box(3, type: 2, height: 6), box(4, type: 4, height: 7)]
        let plan = FloatPagePlan.select(from: queue, spanning: false, forced: false,
                                        height: 20, minimum: 15, glues: [:])
        XCTAssertEqual(plan?.indices, [1, 2])
        // The minimum is strict, while the height test permits an exact fill.
        XCTAssertNil(FloatPagePlan.select(from: queue, spanning: false, forced: false,
                                          height: 20, minimum: nil, glues: [:]))
    }

    func testForcedPageStillHonoursHeightWidthClassAndOrder() {
        let queue = [box(1, height: 22), box(2), box(3, type: 2, spanning: true),
                     box(4, type: 2), box(5, type: 4, options: "b")]
        let plan = FloatPagePlan.select(from: queue, spanning: false, forced: true,
                                        height: 20, minimum: 20, glues: [:])
        XCTAssertEqual(plan?.indices, [4])
    }

    func testOnlyAnOddQuotientBlocksAnOtherwiseReadyFloatPage() {
        for spanning in [false, true] {
            for (first, second, blocked) in [(10, 2, true), (2, 10, false), (6, 3, false), (4, 3, true)] {
                let queue = [box(1, type: Int64(first), height: 150, spanning: spanning, options: "t"),
                             box(2, type: Int64(second), height: 120, spanning: spanning)]
                let page = FloatPagePlan.select(from: queue, spanning: spanning, forced: false, height: 200,
                                                minimum: 100, glues: [:])
                XCTAssertEqual(page?.indices, blocked ? nil : [1])
            }
        }
    }

    func testPackingUsesLiveSeparationAndFirstBoxFallbacks() throws {
        let first = FloatPageSkips(top: .init(stretch: .init(amountSP: 65536, order: 1)),
                                   separation: .init(widthSP: 40),
                                   bottom: .init(stretch: .init(amountSP: 65536, order: 1)))
        let queue = [box(2, skips: first), box(1)]
        let plan = try XCTUnwrap(FloatPagePlan.select(from: queue, spanning: false, forced: false, height: 44,
            minimum: 19, glues: [44: .init(stretch: .init(amountSP: 131072, order: 1)), 47: .init(widthSP: 80)]))
        var page = BarenPage(widthSP: 100, heightSP: 100), writes = [9]
        try plan.place(in: &page, x: 12, top: 3, writes: &writes)
        XCTAssertEqual(page.anchors.map(\.xSP), [12, 12])
        XCTAssertEqual(page.anchors.map(\.ySP), [9, 31])
        XCTAssertEqual(writes, [9, 2, 1])
    }

    func testLiveBottomSkipChangesTheSpaceAboveTheFirstBox() throws {
        let fallback = FloatPageSkips(top: .init(stretch: .init(amountSP: 65536, order: 1)))
        for spanning in [false, true] {
            let queue = [box(1, spanning: spanning, skips: fallback)]
            let bottom = TeXGlue(stretch: .init(amountSP: 3 * 65536, order: 1))
            let plan = try XCTUnwrap(FloatPagePlan.select(from: queue, spanning: spanning, forced: true,
                height: spanning ? 51 : 50, minimum: nil, glues: [spanning ? 48 : 45: bottom]))
            var page = BarenPage(widthSP: 100, heightSP: 100), writes: [Int] = []
            try plan.place(in: &page, x: 0, top: 5, writes: &writes)
            // After packing the box, the remaining 40sp split 1:3.
            XCTAssertEqual(page.anchors.map(\.ySP), [15])
        }
    }

    func testSpanningDepthAffectsPackingOnly() throws {
        let queue = [box(1, spanning: true), box(2, spanning: true)]
        let plan = try XCTUnwrap(FloatPagePlan.select(from: queue, spanning: true, forced: false, height: 23,
            minimum: 22, glues: [43: .init(widthSP: 90), 46: .init(widthSP: 3), 47: .init(widthSP: 3)]))
        var page = BarenPage(widthSP: 100, heightSP: 100), writes: [Int] = []
        try plan.place(in: &page, x: 0, top: 7, writes: &writes)
        XCTAssertEqual(page.anchors.map(\.ySP), [10, 24])
        XCTAssertEqual(writes, [1, 2])
    }
}
