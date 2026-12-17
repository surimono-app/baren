import XCTest
import BarenParagraph

final class FourStepLineTests: XCTestCase {
    private typealias Line = FourStepLine
    private typealias Word = Line.Word
    private let gap = TeXGlue(widthSP: 196_608, stretch: .init(amountSP: 20_000), shrink: .init(amountSP: 20_000))
    private let av: [Line.Glyph] = [
        .init(advanceSP: 491_521, weight: .full, kernAfterSP: -72_819),
        .init(advanceSP: 491_521, weight: .half)
    ]

    private func pair(_ capacity: Int64) throws -> [Word] {
        try [TeXGlue(), gap].map { try Word(av, leading: $0, stretchSP: capacity, shrinkSP: capacity) }
    }

    // Original plain pdfTeX 1.40.29, cmr10 at 10pt, autoexpand 40 40 10,
    // efcode A=1000, V/B=500. In both spellings the kern remains -72819sp
    // after packing, but only the TFM-generated kern reduces net capacity.
    func testSelectedLinesUsePhysicalRatesInsteadOfProvisionalGlue() throws {
        let input = try pair(26_579)
        let explicit = try Word(av, leading: gap, stretchSP: 29_492, shrinkSP: 29_492)
        let tail = try Word(av, leading: gap, stretchSP: 26_579, shrinkSP: 26_579)
        let words = input + [explicit, explicit, tail]
        let breaks = try XCTUnwrap(TeXLineBreaker.firstPass(
            words.map(\.segment), measureSP: 2_057_054, fourStepExpansionSP: words.map(\.capacitySP)))
        XCTAssertEqual(breaks.lines.map(\.end), [2, 4, 5])
        var start = 0
        for (i, selected) in breaks.lines.enumerated() {
            let result = try Line(words[start..<selected.end], measureSP: selected.measure.widthSP,
                                  terminal: selected.end == words.count)
            XCTAssertEqual(result.words[0].map(\.horizontalPermille), [[1030, 1020], [1030, 1010], [1000, 1000]][i])
            XCTAssertEqual(result.words[0].map(\.xSP), [0, i == 2 ? 418_702 : 433_448])
            XCTAssertEqual(result.residualSP, [-9_152, 678, 1_146_831][i])
            XCTAssertEqual(result.endSP, [2_057_054, 2_057_054, 910_223][i])
            if i < 2 { XCTAssertEqual(result.words[1].first?.xSP, [1_122_255, 1_127_170][i]) }
            start = selected.end
        }
    }

    // Cross-check the package implementation against the separately fixed
    // original forced-line witnesses, including both 1sp step boundaries.
    func testSignedRateThresholdsKeepTheWholeKern() throws {
        typealias Reference = StockCMRAVPackingReference
        for (origin, capacity): (Reference.Kern, Int64) in [(.tfm, 26_579), (.explicit, 29_492)] {
            let words = try pair(capacity)
            for magnitude: Int64 in [5_980, 5_981, 6_635, 6_636, 11_933, 11_934, 13_241, 13_242, 70_000] {
                for delta in [-magnitude, magnitude] {
                    let expected = try Reference.evaluate(origin, shortfallSP: delta)
                    let line = try Line(words[...], measureSP: 2_017_054 + delta, terminal: false)
                    XCTAssertEqual(line.endSP, 2_017_054 + delta)
                    XCTAssertEqual(line.words[1][0].xSP, expected.wordSP + expected.gapSP)
                    for pair in line.words {
                        XCTAssertEqual(pair.map { $0.horizontalPermille - 1000 }, [expected.aRate, expected.vRate])
                        XCTAssertEqual(pair[1].xSP - pair[0].xSP - pair[0].advanceSP, -72_819)
                    }
                }
            }
        }
    }

    // AV, A\kern-72819sp V, ABAB, joined with two unbreakable 3pt
    // skips plus/minus 20000sp, forced line end. \pdfsavepos markers at word
    // boundaries and between explicit letters. Each Tm has y scale 1.
    func testMixedLinePositionsAndCumulativeGlueRounding() throws {
        let ab: [Line.Glyph] = [.init(advanceSP: 491_521, weight: .full), .init(advanceSP: 464_215, weight: .half)]
        let words = try [pair(26_579)[0], pair(29_492)[1], Word(ab + ab, leading: gap, stretchSP: 57_892, shrinkSP: 57_892)]
        let rows: [(Int64, [Int64], [Int64])] = [
            (-81_000, [970, 990], [0, 1_085_719, 1_489_675, 2_171_438, 2_648_213, 3_107_786, 3_584_561]),
            (-57, [1000, 1000], [0, 1_106_802, 1_525_504, 2_213_605, 2_705_126, 3_169_341, 3_660_862]),
            (57, [1000, 1000], [0, 1_106_860, 1_525_562, 2_213_719, 2_705_240, 3_169_455, 3_660_976]),
            (81_000, [1030, 1010], [0, 1_127_943, 1_561_391, 2_255_886, 2_762_153, 3_231_010, 3_737_277])
        ]
        for (delta, rates, positions) in rows {
            let line = try Line(words[...], measureSP: 4_125_134 + delta, terminal: false)
            let glyphs = line.words.flatMap { $0 }
            XCTAssertEqual(glyphs.map(\.horizontalPermille), Array(repeating: rates, count: 4).flatMap { $0 })
            XCTAssertEqual([glyphs[0].xSP] + glyphs.dropFirst(2).map(\.xSP), positions)
            XCTAssertEqual(glyphs[3].xSP - glyphs[2].xSP - glyphs[2].advanceSP, -72_819)
            XCTAssertEqual(line.endSP, 4_125_134 + delta)
        }
    }

    func testFinalFillActsOnTheResidualAfterShrinkOvershoots() throws {
        let words = try pair(26_579)
        let tight = try Line(words[...], measureSP: 2_017_054 - 19_999, terminal: true)
        XCTAssertEqual(tight.words[0].map(\.horizontalPermille), [980, 990])
        XCTAssertEqual(tight.residualSP, 9_491)
        XCTAssertEqual(tight.words[1][0].xSP, 1_092_086)
        XCTAssertEqual(tight.endSP, 1_987_564)
        let wide = try Line(words[...], measureSP: 2_017_055, terminal: true)
        XCTAssertEqual(wide.endSP, 2_017_054)
        XCTAssertEqual(wide.words[0].map(\.horizontalPermille), [1000, 1000])
    }

    func testRejectsHistoryDependentZeroRatioButNotZeroDemand() throws {
        // A nonzero shortfall rounding to a zero expansion ratio is distinct
        // from a nonzero ratio selecting zero physical rates. For -1sp, the
        // original TFM gap delta was 0sp in isolation, +9491sp after -19999sp,
        // and -9491sp after +19999sp. Do not guess a prior box's glue state.
        for (limit, threshold): (Int64, Int64) in [(26_579, 27), (29_492, 30)] {
            let words = try pair(limit)
            for delta in [-threshold + 1, -1, 1, threshold - 1] {
                XCTAssertThrowsError(try Line(words[...], measureSP: 2_017_054 + delta, terminal: false))
            }
            for delta in [-threshold, 0, threshold] {
                let line = try Line(words[...], measureSP: 2_017_054 + delta, terminal: false)
                XCTAssertEqual(line.endSP, 2_017_054 + delta)
                XCTAssertEqual(line.words[0].map(\.horizontalPermille), [1000, 1000])
            }
        }
    }

    // Original cmr10 at 655399sp, two A words, same skip and forced
    // line end. At -1%, 491550 * .99 = 486634.5sp rounds UP, not down
    // as it would if the signed loss were separately rounded away from zero.
    func testHalfSPTiesRoundTheWholePhysicalAdvance() throws {
        let a = Line.Glyph(advanceSP: 491_550, weight: .full)
        let words = try [TeXGlue(), gap].map { try Word([a], leading: $0, stretchSP: 19_662, shrinkSP: 19_662) }
        let rows: [(Int64, Int64, Int64)] = [
            (-30_000, 970, 476_804), (-10_000, 990, 486_635),
            (10_000, 1010, 496_466), (30_000, 1030, 506_297)
        ]
        for (delta, scale, advance) in rows {
            let line = try Line(words[...], measureSP: 1_179_708 + delta, terminal: false)
            XCTAssertEqual(line.words[0][0].advanceSP, advance)
            XCTAssertEqual(line.words[1][0].horizontalPermille, scale)
            XCTAssertEqual(line.endSP, 1_179_708 + delta)
        }
    }

    func testProfileAndDimensionGuardsPrecedeArithmetic() throws {
        let mark = Line.Glyph(advanceSP: 491_521, weight: .full)
        for bad: Int64 in [.min, -1, 0, 29_493, .max] {
            XCTAssertThrowsError(try Word(av, stretchSP: bad, shrinkSP: bad))
        }
        XCTAssertThrowsError(try Word(av, stretchSP: 26_579, shrinkSP: 29_492))
        for malformed: [Line.Glyph] in [[], [av[0]], [mark, .init(advanceSP: .max, weight: .full)],
            [.init(advanceSP: 491_521, weight: .full, kernAfterSP: .min), mark],
            [.init(advanceSP: 491_521, weight: .full, kernAfterSP: 1), mark],
            Array(repeating: mark, count: 8193)] {
            XCTAssertThrowsError(try Word(malformed, stretchSP: 1, shrinkSP: 1))
        }
        for invalid: TeXGlue in [.init(widthSP: -1), .init(shrink: .init(amountSP: 1)),
            .init(stretch: .init(amountSP: 1, order: 1)), .init(stretch: .init(amountSP: .max))] {
            XCTAssertThrowsError(try Word(av, leading: invalid, stretchSP: 26_579, shrinkSP: 26_579))
        }
        let words = try pair(26_579)
        for width: Int64 in [.min, 0, 1_073_741_824, .max] {
            XCTAssertThrowsError(try Line(words[...], measureSP: width, terminal: false))
        }
        XCTAssertThrowsError(try Line(words[0..<0], measureSP: 1, terminal: false))
        let long = Array(repeating: words[0], count: 4097)
        XCTAssertThrowsError(try Line(long[...], measureSP: 1, terminal: false))
    }
}
