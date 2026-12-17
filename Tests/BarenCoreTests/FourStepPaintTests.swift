import Foundation
import XCTest
import BarenParagraph
@testable import BarenCore

final class FourStepPaintTests: XCTestCase {
    private typealias Paint = FourStepPaint
    private let av: [FourStepLine.Word.Slot] = [.init(65, weight: .full), .init(86, weight: .half)]
    private let gap = TeXGlue(widthSP: 196_608, stretch: .init(amountSP: 20_000), shrink: .init(amountSP: 20_000))

    private func plan(_ delta: Int64, start: Int64 = -70_001, baseline: Int64 = 700_021,
                      terminal: Bool = false) throws -> Paint {
        let tfm = try TeXFontMetrics(data: Data(PackageResources.cmr10_tfm))
        return try Paint([(av, .init()), (av, gap)], in: tfm, sizeSP: 655_360,
                         originSP: start, baselineSP: baseline, measureSP: 2_017_054 + delta, terminal: terminal)
    }

    /// Original plain pdfTeX 1.40.29, cmr10, 40/40/10 autoexpand,
    /// efcode A=1000, V=500. Two AVs separated by 3pt plus/minus
    /// 20000sp. Compare Tm rates and the two pdfsavepos word intervals.
    func testMixedRatesKeepTheSameVerticalScaleAndPhysicalAnchors() throws {
        for (delta, scales, starts, ends): (Int64, [Int64], [Int64], [Int64]) in [
            (-53_158, [960, 980, 960, 980], [0, 399_041, 1_083_164, 1_482_205], [880_732, 1_963_896]),
            (5_981, [1010, 1000, 1010, 1000], [0, 423_617, 1_107_897, 1_531_514], [915_138, 2_023_035]),
            (53_158, [1040, 1020, 1040, 1020], [0, 438_363, 1_130_498, 1_568_861], [939_714, 2_070_212])
        ] {
            let p = try plan(delta)
            XCTAssertEqual(p.sizeSP, 655_360)
            XCTAssertEqual(p.spans.map(\.horizontalPermille), scales)
            let glyphs = p.spans.flatMap(\.glyphs)
            XCTAssertEqual(glyphs.map(\.code), [65, 86, 65, 86])
            XCTAssertEqual(glyphs.map(\.wordIndex), [0, 0, 1, 1])
            XCTAssertEqual(glyphs.map(\.slotIndex), [0, 1, 0, 1])
            XCTAssertEqual(glyphs.map { $0.xSP + 70_001 }, starts)
            XCTAssertEqual(glyphs.filter { $0.slotIndex == 1 }.map { $0.xSP + 70_001 + $0.advanceSP }, ends)
            XCTAssertEqual(p.endSP, ends.last! - 70_001)
            for (index, span) in p.spans.enumerated() {
                XCTAssertEqual(span.glyphs.count, 1)
                XCTAssertEqual(span.glyphs.first?.localXSP, 0)
                let m = span.matrix
                XCTAssertEqual([m.a, m.b, m.c, m.d], [Double(scales[index]) / 1000, 0, 0, 1])
                XCTAssertEqual([m.e, m.f], [Double(starts[index] - 70_001), 700_021])
            }
        }
    }

    func testOneMatrixDoesNotRescaleKernsGlueOrTheAdvanceTwice() throws {
        let p = try plan(-11_961)
        XCTAssertEqual(p.spans.count, 1)
        let span = try XCTUnwrap(p.spans.first)
        XCTAssertEqual(span.horizontalPermille, 990)
        XCTAssertEqual(span.glyphs.map(\.advanceSP), Array(repeating: 486_606, count: 4))
        let anchors = [0, 413_787, 1_104_700, 1_518_487]
        for (glyph, x) in zip(span.glyphs, anchors) {
            XCTAssertEqual(span.matrix.e + span.matrix.a * glyph.localXSP, Double(x - 70_001), accuracy: 0.000001)
        }
        XCTAssertEqual(p.endSP, 2_005_093 - 70_001)
        // Terminal fill: unused width is not part of the painted extent.
        let terminal = try plan(53_158, start: 0, terminal: true)
        XCTAssertEqual(terminal.spans.map(\.horizontalPermille), [1000])
        XCTAssertEqual(terminal.endSP, 2_017_054)
    }

    func testRejectsConflictingFontWeightsAcrossWordsAndInvalidExtents() throws {
        let tfm = try TeXFontMetrics(data: Data(PackageResources.cmr10_tfm))
        let halfA = FourStepLine.Word.Slot(65, weight: .half)
        XCTAssertThrowsError(try Paint([(av, .init()), ([halfA], gap)], in: tfm, sizeSP: 655_360,
                                       originSP: 0, baselineSP: 0, measureSP: 1_598_352, terminal: false))
        for value: Int64 in [.min, -1_073_741_824, 1_073_741_824, .max] {
            XCTAssertThrowsError(try plan(-53_158, start: value))
            XCTAssertThrowsError(try plan(-53_158, baseline: value))
        }
        XCTAssertEqual(try plan(53_158, start: 1_073_741_823 - 2_070_212).endSP, 1_073_741_823)
        XCTAssertThrowsError(try plan(53_158, start: 1_073_741_824 - 2_070_212))
        // A large negative explicit kern can put an earlier advance
        // beyond the end of the word. Check each extent, not just endSP.
        let overlap: [FourStepLine.Word.Slot] = [
            .init(65, weight: .full, explicitKernAfterSP: -491_520), .init(105, weight: .half)
        ]
        let nearEdge: Int64 = 1_073_741_823 - 491_521
        func overlapped(at x: Int64) throws -> Paint {
            try Paint([(overlap, .init())], in: tfm, sizeSP: 655_360,
                      originSP: x, baselineSP: 0, measureSP: 655_360, terminal: true)
        }
        XCTAssertLessThan(try overlapped(at: nearEdge).endSP, 1_073_741_823)
        XCTAssertThrowsError(try overlapped(at: nearEdge + 1))
        XCTAssertThrowsError(try plan(-1))
    }
}
