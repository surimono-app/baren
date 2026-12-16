import XCTest

final class PDFTeXCMExpansionReferenceTests: XCTestCase {
    private typealias Ref = PDFTeXCMExpansionReference
    private let widths: [Int64] = [4_010_811, 4_050_133, 4_089_454, 4_128_776, 4_168_098, 4_207_419]
    // These memberships are transcribed observation, never selected by the helper.
    private let plainMembers: [[Int64]] = [
        [1, 1, 1, 1, 1], [1, 1, 1, 1, 1], [1, 1, 1, 1, 1],
        [2, 2, 1], [2, 2, 1], [2, 2, 1],
    ]
    private let observedMode2Members: [[Int64]] = Array(repeating: [2, 2, 1], count: 6)

    func testModeTwoAloneMakesTheNarrowTwoWordCandidateEligible() throws {
        let natural: Int64 = 4_128_776
        let finiteShrink: Int64 = 32_800 // plain TeX uppercase sfcode spacing, not nominal .5 pt
        let runs = [Ref.Run(glyphCount: 8)]
        let masked = [Ref.Run(glyphCount: 8, weight: 0)]
        for (index, raw) in [-117_965, -78_643, -39_322].enumerated() {
            let gap = widths[index] - natural
            XCTAssertEqual(gap, Int64(raw))
            XCTAssertEqual(try Ref.scoredShortfall(gap, mode: .disabled, runs: runs), Int64(raw))
            XCTAssertEqual(try Ref.scoredShortfall(gap, mode: .packOnly, runs: runs), Int64(raw))
            XCTAssertEqual(try Ref.scoredShortfall(gap, mode: .scoreAndPack, runs: masked), Int64(raw))
            XCTAssertLessThan(gap, -finiteShrink)
            let active = try Ref.scoredShortfall(gap, mode: .scoreAndPack, runs: runs)
            XCTAssertEqual(active, -19_661)
            XCTAssertGreaterThanOrEqual(active, -finiteShrink)
        }
    }

    func testDerivedSignedShortfallAtAndBeyondCapacity() throws {
        // Formula consequences only; not observations from the pdfTeX fixture.
        // At ±40, each cmr10 slot-65 advance changes by 19,661 SP.
        let eightGlyphs = [Ref.Run(glyphCount: 8)]
        let capacity = 8 * Int64(19_661)
        XCTAssertEqual(try Ref.scoredShortfall(39_322, mode: .scoreAndPack, runs: eightGlyphs), 19_661)
        for sign: Int64 in [-1, 1] {
            XCTAssertEqual(try Ref.scoredShortfall(sign * capacity, mode: .scoreAndPack,
                                                   runs: eightGlyphs), 0)
            XCTAssertEqual(try Ref.scoredShortfall(sign * (capacity + 1), mode: .scoreAndPack,
                                                   runs: eightGlyphs), sign)
        }
    }

    func testDerivedHalfStepTruncatesBeforeRestoringTheSign() throws {
        // Four glyphs have 78,644 SP capacity. Quartering and halving
        // truncates 19,661 / 2 to 9,830 rather than rounding to 9,831.
        // This is derived from the formula, not from an original log.
        let fourGlyphs = [Ref.Run(glyphCount: 4)]
        XCTAssertEqual(try Ref.scoredShortfall(39_322, mode: .scoreAndPack, runs: fourGlyphs), 9_830)
        XCTAssertEqual(try Ref.scoredShortfall(-39_322, mode: .scoreAndPack, runs: fourGlyphs), -9_830)
    }

    func testExactRatesForTranscribedOriginalPDFTeXLines() throws {
        let baseline = plainMembers.map { Array(repeating: Int64(0), count: $0.count) }
        let packOnly: [[Int64]] = [
            [40, 40, 40, 40, 0], [40, 40, 40, 40, 0], [40, 40, 40, 40, 0],
            [0, 0, 0], [10, 10, 0], [20, 20, 0],
        ]
        let scoreAndPack: [[Int64]] = [
            [-30, -30, 0], [-20, -20, 0], [-10, -10, 0],
            [0, 0, 0], [10, 10, 0], [20, 20, 0],
        ]
        let observations: [(Ref.Mode, Int64, [[Int64]], [[Int64]])] = [
            (.disabled, 1_000, plainMembers, baseline),
            (.packOnly, 1_000, plainMembers, packOnly),
            (.scoreAndPack, 1_000, observedMode2Members, scoreAndPack),
            (.scoreAndPack, 0, plainMembers, baseline),
        ]
        var checked = 0
        for (mode, weight, members, rates) in observations {
            for (index, lines) in members.enumerated() {
                XCTAssertEqual(lines.reduce(0, +), 5)
                for (line, words) in lines.enumerated() {
                    let glyphs = words * 4
                    let natural = glyphs * 491_521 + (words - 1) * 196_608
                    let actual = try Ref.selectedRate(widths[index] - natural, mode: mode,
                        runs: [Ref.Run(glyphCount: glyphs, weight: weight)],
                        absorbsPositiveGapWithInfiniteGlue: line == lines.count - 1)
                    XCTAssertEqual(actual, rates[index][line])
                    checked += 1
                }
            }
        }
        XCTAssertEqual(checked, 90)
    }

    func testRoundedAdvanceAndPhysicalResidualMatchTheFixture() throws {
        XCTAssertEqual(try Ref.stockAdvance(rate: -30), 476_775)
        XCTAssertEqual(try Ref.stockAdvance(rate: 0), 491_521)
        XCTAssertEqual(try Ref.stockAdvance(rate: 40), 511_182)
        let rates: [Int64] = [-30, -20, -10, 0, 10, 20]
        let residual = try zip(widths, rates).map { pair -> Int64 in
            let (width, rate) = pair
            return width - 8 * (try Ref.stockAdvance(rate: rate)) - 196_608
        }
        XCTAssertEqual(residual, [3, -3, -2, 0, 2, 3])
    }

    func testDisabledModeAndPackingOnlyScoringDoNotValidateRuns() throws {
        let invalid = [Ref.Run(glyphCount: -7, naturalAdvanceSP: -14, weight: -1)]
        XCTAssertEqual(try Ref.scoredShortfall(Int64.min, mode: .disabled, runs: invalid), Int64.min)
        XCTAssertEqual(try Ref.scoredShortfall(Int64.min, mode: .packOnly, runs: invalid), Int64.min)
        XCTAssertEqual(try Ref.selectedRate(Int64.min, mode: .disabled, runs: invalid), 0)
    }

    func testUnwitnessedWeightsAndConfigurationsRemainExplicitErrors() throws {
        let known = Ref.Run(glyphCount: 4)
        let otherRate = Ref.Run(glyphCount: 4, configuration: .init(stretch: 20))
        let zero = Ref.Run(glyphCount: 4, weight: 0)
        for (inputs, expected) in [
            ([known, otherRate], Ref.Failure.unsupportedConfiguration),
            ([known, zero], .mixedWeights),
            ([Ref.Run(glyphCount: 4, weight: 999)], .unsupportedWeight),
            ([Ref.Run(glyphCount: 4, naturalAdvanceSP: 491_520)], .unsupportedStockMetric),
            ([Ref.Run(glyphCount: 4, texSlot: 66)], .unsupportedStockMetric),
            ([Ref.Run(glyphCount: 4, configuration: .init(autoExpand: false))], .unsupportedConfiguration),
        ] {
            XCTAssertThrowsError(try Ref.scoredShortfall(-117_965, mode: .scoreAndPack, runs: inputs)) {
                XCTAssertEqual($0 as? Ref.Failure, expected)
            }
        }
        XCTAssertThrowsError(try Ref.selectedRate(-10_500, mode: .scoreAndPack, runs: [.init(glyphCount: 8)])) {
            XCTAssertEqual($0 as? Ref.Failure, .unwitnessedIntermediateRounding)
        }
        XCTAssertThrowsError(try Ref.selectedRate(-19_661, mode: .scoreAndPack, runs: [.init(glyphCount: 8)])) {
            XCTAssertEqual($0 as? Ref.Failure, .unwitnessedStepBoundary)
        }
        XCTAssertThrowsError(try Ref.selectedRate(Int64.min, mode: .scoreAndPack, runs: [known])) {
            XCTAssertEqual($0 as? Ref.Failure, .dimensionOutsideProfile)
        }
    }
}
