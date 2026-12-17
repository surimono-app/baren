import Foundation
import XCTest
import BarenParagraph
@testable import BarenCore

final class FourStepFontMeasurementTests: XCTestCase {
    private typealias Word = FourStepLine.Word
    private typealias Weight = FourStepLine.Glyph.Weight
    private let gap = TeXGlue(widthSP: 196_608, stretch: .init(amountSP: 20_000), shrink: .init(amountSP: 20_000))

    private func font() throws -> TeXFontMetrics {
        try TeXFontMetrics(data: Data(PackageResources.cmr10_tfm))
    }

    /// Original plain pdfTeX 1.40.29, cmr10, autoexpand 40 40 10.
    /// The generated kern costs 2913sp before weighting. Half weight
    /// reduces that to 1457sp, *not* the 1456sp of a single 2% step.
    func testKernChargeUsesLeftWeightAfterFullRateRounding() throws {
        let tfm = try font()
        let cases: [(Weight, Weight, Int64, Int64)] = [
            (.full, .half, 26_579, 29_492), (.half, .full, 28_035, 29_492),
            (.full, .full, 36_409, 39_322), (.half, .half, 18_205, 19_662)
        ]
        for (left, right, auto, explicit) in cases {
            for (kern, expected): (Int64?, Int64) in [(nil, auto), (-72_819, explicit)] {
                let slots: [Word.Slot] = [.init(65, weight: left, explicitKernAfterSP: kern), .init(86, weight: right)]
                let word = try Word(measuring: slots, in: tfm, sizeSP: 655_360, leading: gap)
                XCTAssertEqual(word.segment.widthSP, 910_223)
                XCTAssertEqual(word.capacitySP, expected)
                XCTAssertEqual(word.segment.leading, gap)
                for sign: Int64 in [-1, 1] {
                    let measure = 2_017_054 + sign * expected * 2
                    let line = try FourStepLine([word, word][...], measureSP: measure, terminal: false)
                    XCTAssertEqual(line.words[0].map(\.horizontalPermille), [left, right].map { 1000 + sign * $0.rawValue / 25 })
                    XCTAssertEqual(line.words[0][1].xSP - line.words[0][0].advanceSP, -72_819)
                    XCTAssertEqual(line.endSP, measure)
                }
            }
        }
    }

    // Width, demerit input and physical positions are independently
    // observable. A score one sp before the full-capacity threshold may
    // differ even when both widths lead to the same selected glyphs.
    func testWeightedKernsAcrossPhysicalSizesReachScoringAndPacking() throws {
        let tfm = try font()
        let cases: [(String, Int64, Weight, Weight, Int64, Int64, Int64, Int64)] = [
            ("Pa", 524_288, .full, .full, 604_389, 24_175, 3, 824_588),
            ("To", 786_432, .half, .full, 895_660, 25_778, 3, 1_116_734),
            ("va", 655_399, .half, .half, 637_195, 12_744, 0, 845_818),
            ("AW", 655_360, .half, .full, 1_092_268, 35_317, 9, 1_322_736),
            ("AB", 655_360, .half, .half, 955_736, 19_116, 1, 1_171_461),
            ("Yo", 655_360, .full, .half, 764_588, 24_030, 3, 983_040)
        ]
        for (text, size, left, right, width, capacity, badness, secondX) in cases {
            let codes = Array(text.utf8)
            let slots: [Word.Slot] = [.init(codes[0], weight: left), .init(codes[1], weight: right)]
            let first = try Word(measuring: slots, in: tfm, sizeSP: size)
            let other = try Word(measuring: slots, in: tfm, sizeSP: size, leading: gap)
            let words = [first, other, other]
            XCTAssertEqual(first.segment.widthSP, width)
            XCTAssertEqual(first.capacitySP, capacity)
            let measure = 2 * width + gap.widthSP + 2 * capacity - 1
            let scored = try XCTUnwrap(TeXLineBreaker.firstPass(
                words.map(\.segment), measureSP: measure, fourStepExpansionSP: words.map(\.capacitySP)))
            XCTAssertEqual(scored.lines.first?.end, 2)
            XCTAssertEqual(scored.lines.first?.badness, badness)
            let line = try FourStepLine(words[..<2], measureSP: measure, terminal: false)
            XCTAssertEqual(line.words[1][0].xSP, secondX)
            XCTAssertEqual(line.endSP, measure)
        }
    }

    func testRefusesInconsistentSlotWeightsAndBoundaryPrograms() throws {
        let tfm = try font()
        let a = Word.Slot(65, weight: .full)
        XCTAssertThrowsError(try Word(measuring: [a, .init(65, weight: .half)], in: tfm, sizeSP: 655_360))

        // Keep an otherwise readable metric with an independent boundary
        // program. The first and last instructions flag different boundaries.
        for left in [true, false] {
            var data = Data(PackageResources.cmr10_tfm)
            func count(_ index: Int) -> Int { Int(data[index * 2]) * 256 + Int(data[index * 2 + 1]) }
            let start = 6 + count(1) + count(3) - count(2) + 1 + (4...7).map(count).reduce(0, +)
            let offset = 4 * (left ? start + count(8) - 1 : start)
            data.replaceSubrange(offset..<(offset + 4), with: [255, 65, 0, 0])
            let boundary = try TeXFontMetrics(data: data)
            XCTAssertEqual(boundary.rightBoundaryCharacter == nil, left)
            XCTAssertEqual(boundary.width(of: 65, at: 655_360), 491_521)
            XCTAssertThrowsError(try Word(measuring: [a], in: boundary, sizeSP: 655_360))
        }
    }

    func testRejectsMissingSlotsLigaturesAndInvalidExplicitKerns() throws {
        let tfm = try font()
        let a = Word.Slot(65, weight: .full)
        let v = Word.Slot(86, weight: .half)
        for slots: [Word.Slot] in [[], [.init(255, weight: .full)], [.init(102, weight: .full), .init(105, weight: .full)],
            [.init(65, weight: .full, explicitKernAfterSP: 0)], Array(repeating: a, count: 8193)] {
            XCTAssertThrowsError(try Word(measuring: slots, in: tfm, sizeSP: 655_360))
        }
        for size: Int64 in [.min, 0, 1 << 27, .max] {
            XCTAssertThrowsError(try Word(measuring: [a, v], in: tfm, sizeSP: size))
        }
        for k: Int64 in [.min, -491_521, 1, .max] {
            XCTAssertThrowsError(try Word(measuring: [.init(65, weight: .full, explicitKernAfterSP: k), v],
                                          in: tfm, sizeSP: 655_360))
        }
        let separate = try Word(measuring: [.init(65, weight: .full, explicitKernAfterSP: 0), v],
                                 in: tfm, sizeSP: 655_360)
        XCTAssertEqual(separate.segment.widthSP, 983_042)
        XCTAssertEqual(separate.capacitySP, 29_492)
    }
}
