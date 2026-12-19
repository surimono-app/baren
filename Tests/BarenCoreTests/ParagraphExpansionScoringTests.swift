import XCTest
@testable import BarenParagraph

final class ParagraphExpansionScoringTests: XCTestCase {
    func testSignedLigatureVariationAppliesOnlyToEligibleEdges() throws {
        let both = LineMarginVariation(amountSP: 50, stretch: true, shrink: true)
        let negative = LineMarginVariation(amountSP: -40, stretch: true, shrink: false)
        let word = LineSegment(widthSP: 2_000)
        let scores = try HyphenatedLineScores([word, word], stretchSteps: 20, shrinkSteps: 10) { range in
            let margin = LineScoringMargin(leftSP: 0, rightSP: 0,
                leftVariation: range.lowerBound == 0 ? both : nil, rightVariation: negative)
            return LineSpellingScore(margins: margin, capacity: .init(stretchSP: 100, shrinkSP: 100))
        }
        XCTAssertEqual(scores.residual(500, from: 0, to: 2, includeRight: true), 310)
        XCTAssertEqual(scores.residual(500, from: 0, to: 2, includeRight: false), 350)
        XCTAssertEqual(scores.residual(-500, from: 0, to: 2, includeRight: true), -250)
        XCTAssertEqual(scores.residual(500, from: 1, to: 2, includeRight: true), 360)
        XCTAssertEqual(LineExpansionCapacity.residual(90, capacity: 80, steps: 20, left: both, right: both), 90)
        XCTAssertEqual(LineExpansionCapacity.residual(-90, capacity: 0, steps: 0, right: both), -90)
        let invalid = LineMarginVariation(amountSP: .min, stretch: true, shrink: true)
        let margin = LineScoringMargin(leftSP: 0, rightSP: 0, rightVariation: invalid)
        XCTAssertThrowsError(try TeXLineBreaker.firstPass([word], measureSP: 3000, scoringMargins: [margin]))
        XCTAssertThrowsError(try HyphenatedLineScores([word], stretchSteps: 0, shrinkSteps: 0) { _ in
            LineSpellingScore(margins: margin, capacity: nil)
        })
    }

    func testSpellingScoresCombineASuffixWholeMiddleWordsAndAPrefix() throws {
        let cut = LineSegment(widthSP: 2_000, hyphenWidthSP: 40, automaticHyphen: true)
        let last = LineSegment(widthSP: 2_000)
        let items = [cut, cut, last, cut, last, cut, last]
        let scores = try HyphenatedLineScores(items, stretchSteps: 20, shrinkSteps: 10) { range in
            let lower = Int64(range.lowerBound), upper = Int64(range.upperBound)
            let value = 100 * (lower + 1) + upper
            return LineSpellingScore(margins: .init(leftSP: -2 * lower, rightSP: 3 * upper),
                                     capacity: .init(stretchSP: value, shrinkSP: 2 * value))
        }
        // 1..<3, 3..<5 and 5..<6 contribute 203, 405 and 606.
        XCTAssertEqual(scores.residual(6000, from: 1, to: 6, includeRight: true), 4802)
        XCTAssertEqual(scores.residual(-6000, from: 1, to: 6, includeRight: false), -3574)
        // Within one word the shape of the exact slice takes precedence.
        XCTAssertEqual(scores.residual(6000, from: 1, to: 2, includeRight: true), 5802)
        XCTAssertEqual(scores.residual(10, from: 1, to: 6, includeRight: true), 30)
    }

    func testLaterPassMeasuresEachSpellingOnceAndRejectsAnOpenWord() throws {
        let cut = LineSegment(widthSP: 100, hyphenWidthSP: 20, automaticHyphen: true)
        let last = LineSegment(widthSP: 200)
        let items = [cut, cut, last, cut, last, last]
        var visited: [Range<Int>] = []
        let result = try TeXLineBreaker.laterPasses(items, measureSP: 300, settings: .init(),
                                                   stretchSteps: 20, shrinkSteps: 20) { range in
            visited.append(range)
            return LineSpellingScore(margins: .init(leftSP: 1, rightSP: 2),
                                     capacity: .init(stretchSP: 10, shrinkSP: 10))
        }
        XCTAssertEqual(result.lines.last?.end, items.count)
        XCTAssertEqual(visited, [0..<1, 0..<2, 0..<3, 1..<2, 1..<3, 2..<3, 3..<4, 3..<5, 4..<5, 5..<6])
        for invalid in [[cut], Array(repeating: cut, count: 64) + [last],
                        [LineSegment(widthSP: 100, automaticHyphen: true), last],
                        [LineSegment(widthSP: 100, hyphenWidthSP: 5), last]] {
            XCTAssertThrowsError(try TeXLineBreaker.laterPasses(invalid, measureSP: 300, settings: .init(),
                                                               stretchSteps: 0, shrinkSteps: 0) { _ in
                LineSpellingScore(margins: nil, capacity: nil)
            })
        }
        XCTAssertThrowsError(try TeXLineBreaker.laterPasses(items, measureSP: 300, settings: .init(),
                                                           stretchSteps: 0, shrinkSteps: 1) { _ in
            LineSpellingScore(margins: nil, capacity: .init(stretchSP: 1, shrinkSP: 0))
        })
    }

    // Plain pdfTeX 1.40.29, cmr10 at 10pt, autoexpand 40 40 10,
    // efcode A=1000, V=500, pdfadjustspacing=2, pdfprotrudechars=0.
    // Both AV and A\kern-72819sp V measure 910223sp. Their signed limits
    // differ because only the TFM kern contributes to scoring capacity.
    private let tfm: Int64 = 26_579
    private let manual: Int64 = 29_492
    private let naturalPair: Int64 = 2_017_054
    private let gap = TeXGlue(widthSP: 196_608, stretch: .init(amountSP: 20_000), shrink: .init(amountSP: 20_000))

    private func words(_ count: Int) -> [LineSegment] {
        (0..<count).map { LineSegment(widthSP: 910_223, leading: $0 == 0 ? .init() : gap) }
    }

    // \noindent W\hskip3pt plus 20000sp minus 20000sp W<same skip>W\par.
    // hsize=2017054sp+delta; pretolerance 100, tolerance 10000, parfill 1fil.
    // First-pass badness from \tracingparagraphs=1. Nil means @secondpass,
    // NOT that the second pass cannot fit two words on the first line.
    func testBreakablePairsMatchOriginalSignedFirstPassLimits() throws {
        let measured: [(delta: Int64, tfm: Int64?, manual: Int64?)] = [
            (-78_985, nil, nil), (-78_984, nil, 100), (-78_983, nil, 99),
            (-74_000, nil, 42), (-73_159, nil, 35), (-73_158, 100, 35), (-73_157, 99, 35),
            (-58_985, 2, 0), (-58_984, 2, 0), (-58_983, 2, 5),
            (-53_159, 0, 5), (-53_158, 0, 5), (-53_157, 4, 5),
            (-1, 4, 5), (0, 0, 0), (1, 4, 5),
            (53_157, 4, 5), (53_158, 0, 5), (53_159, 0, 5),
            (58_983, 2, 5), (58_984, 2, 0), (58_985, 2, 0),
            (73_157, 99, 35), (73_158, 100, 35), (73_225, 100, 36), (73_226, nil, 36),
            (74_000, nil, 42), (78_983, nil, 99), (78_984, nil, 100), (79_051, nil, 100), (79_052, nil, nil)
        ]
        for row in measured {
            for (limit, expected) in [(tfm, row.tfm), (manual, row.manual)] {
                let result = try TeXLineBreaker.firstPass(words(3), measureSP: naturalPair + row.delta,
                                                         fourStepExpansionSP: Array(repeating: limit, count: 3))
                let witness = "\(limit)sp, delta \(row.delta)sp"
                if let b = expected {
                    let lines = try XCTUnwrap(result, witness).lines
                    XCTAssertEqual(lines.map(\.end), [2, 3], witness)
                    XCTAssertEqual(lines.map(\.badness), [b, 0], witness)
                } else {
                    XCTAssertNil(result, witness)
                }
            }
        }
    }

    func testFinalPairUsesInfiniteFillForStretchOnly() throws {
        let input = words(2)
        for (limit, expected): (Int64, Int64) in [(tfm, 4), (manual, 5)] {
            let caps = [limit, limit]
            let wide = try TeXLineBreaker.firstPass(input, measureSP: naturalPair + 1, fourStepExpansionSP: caps)
            let narrow = try TeXLineBreaker.firstPass(input, measureSP: naturalPair - 1, fourStepExpansionSP: caps)
            XCTAssertEqual(wide?.lines.map(\.badness), [0])
            XCTAssertEqual(narrow?.lines.map(\.badness), [expected])
        }
    }

    // Five words, pairs in either order, with a singleton tail. The second
    // pair must not inherit capacity from the preceding line or the tail.
    func testMixedOriginsAndAdjacentFitnessDemerits() throws {
        for (limits, expectedFitness, totals) in [
            ([tfm, tfm, manual, manual, tfm], [0, 1, 2], [22_100, 24_125, 24_225] as [Int64]),
            ([manual, manual, tfm, tfm, manual], [1, 0, 2], [2_025, 14_125, 24_225])
        ] {
            let result = try XCTUnwrap(TeXLineBreaker.firstPass(words(5), measureSP: naturalPair + 73_158,
                                                                 fourStepExpansionSP: limits))
            XCTAssertEqual(result.lines.map(\.end), [2, 4, 5])
            XCTAssertEqual(result.lines.map(\.fitness), expectedFitness)
            XCTAssertEqual(result.lines.map(\.totalDemerits), totals)
            XCTAssertNil(try TeXLineBreaker.firstPass(words(5), measureSP: naturalPair - 73_159,
                                                       fourStepExpansionSP: limits))
        }
    }

    func testScoringDoesNotChangeNaturalGeometryOrOrdinaryPath() throws {
        let input = words(3)
        for delta: Int64 in [-20_001, -20_000, 0, 20_067, 20_068] {
            let measure = naturalPair + delta
            let plain = try TeXLineBreaker.firstPass(input, measureSP: measure)
            let zero = try TeXLineBreaker.firstPass(input, measureSP: measure, fourStepExpansionSP: [0, 0, 0])
            XCTAssertEqual(plain?.lines.map(\.end), (-20_000...20_067).contains(delta) ? [2, 3] : nil)
            XCTAssertEqual(zero?.lines.map(\.totalDemerits), plain?.lines.map(\.totalDemerits))
        }
        let result = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: naturalPair - 53_158,
                                                             fourStepExpansionSP: [tfm, tfm, tfm]))
        XCTAssertEqual(result.lines.first?.badness, 0)
        // The provisional (unexpanded) adjustment exhausts the normal shrink.
        // It is not the final packed gap, which requires a separate glyph pass.
        var provisional = try XCTUnwrap(result.lines.first).adjustment
        XCTAssertEqual(try provisional.width(of: gap), 176_608)
    }

    func testOutOfProfileDataIsRejectedBeforeScoring() throws {
        let input = words(3)
        func reject(_ items: [LineSegment], _ limits: [Int64], _ settings: LineBreakSettings = .init(),
                    line: UInt = #line) {
            XCTAssertThrowsError(try TeXLineBreaker.firstPass(items, measureSP: naturalPair,
                settings: settings, fourStepExpansionSP: limits), line: line) {
                XCTAssertEqual($0 as? ParagraphBreakError, .inputOutsideProfile, line: line)
            }
        }
        reject([], [tfm])
        reject(input, [tfm, tfm])
        reject([input[1]], [tfm])
        reject([.init(widthSP: .max)], [.max])
        reject(Array(repeating: input[0], count: 8193), Array(repeating: tfm, count: 8193))
        for bad: Int64 in [.min, -1, 910_224, .max] { reject(input, [tfm, bad, tfm]) }
        for invalid in [
            LineSegment(widthSP: 100, penalty: 1), .init(widthSP: 100, hyphenWidthSP: 0),
            .init(widthSP: 100, additionalLeading: [.init()]), .init(widthSP: 100, automaticHyphen: true),
            .init(widthSP: 100, leading: .init(stretch: .init(amountSP: 1, order: 1))),
            .init(widthSP: 100, leading: .init(shrink: .init(amountSP: 1))),
            .init(widthSP: -1)
        ] {
            reject([input[0], invalid], [tfm, 1])
        }
        var settings = LineBreakSettings()
        settings.right = gap
        reject(input, [tfm, tfm, tfm], settings)
        settings = LineBreakSettings()
        settings.lastLineFill = TeXGlue()
        reject(input, [tfm, tfm, tfm], settings)
    }

    // pdfLaTeX 1.40.26, cmr10, "A A A", pretolerance 100. Candidate
    // badness from tracingparagraphs on the first pass, with the measure
    // offset from the width of the first two letters and one space.
    func testIndependentStretchAndShrinkStepsWithMarginScoring() throws {
        // The nominal spaceskip is 3pt plus 4000sp minus 4000sp. A
        // space after A has spacefactor 999, unlike a literal hskip.
        let deltas: [Int64] = [-13833, -13700, -10000, -9830, -9829, -1, 1, 9829, 9830, 19659, 19660, 19700, 23661]
        func check(_ stretch: Int64, _ shrink: Int64, _ up: Int64, _ down: Int64,
                   margins: Bool = false, expected: [Int64?]) throws {
            let limits = Array(repeating: LineExpansionCapacity(stretchSP: stretch, shrinkSP: shrink), count: 3)
            // A is expandable. Its lpcode 40 and rpcode 60 are measured
            // against the same quad before and after auto-expansion.
            let edges = Array(repeating: LineScoringMargin(leftSP: 26214, rightSP: 39322), count: 3)
            XCTAssertEqual(deltas.count, expected.count)
            for explicit in [false, true] {
                let gap = TeXGlue(widthSP: 196608, stretch: .init(amountSP: explicit ? 4000 : 3996),
                                  shrink: .init(amountSP: explicit ? 4000 : 4004))
                let items = [LineSegment(widthSP: 491521), .init(widthSP: 491521, leading: gap),
                             .init(widthSP: 491521, leading: gap)]
                for (delta, observed) in zip(deltas, expected) {
                    let result = try TeXLineBreaker.firstPass(items,
                        measureSP: 1179650 + delta - (margins ? 65536 : 0),
                        expansion: limits, stretchSteps: up, shrinkSteps: down,
                        scoringMargins: margins ? edges : nil)
                    // 4003sp of residual shrink fits the adjusted space alone.
                    let badness = explicit && delta == -13833 && shrink == 4915 ? nil : observed
                    let witness = "\(stretch)/\(shrink), \(delta)sp, margins \(margins), hskip \(explicit)"
                    XCTAssertEqual(result?.lines.first?.badness, badness, witness)
                    if badness != nil { XCTAssertEqual(result?.lines.map(\.end), [2, 3], witness) }
                }
            }
        }
        try check(9830, 9830, 20, 20, expected: [0,0,0,0,0,0,0,0,0,0,0,0,100])
        for edges in [false, true] {
            try check(9830, 4915, 4, 2, margins: edges, expected: [99,90,0,0,23,23,23,23,23,23,0,0,100])
        }
        try check(4915, 2458, 4, 2, expected: [nil,nil,nil,nil,nil,3,3,3,0,nil,nil,nil,nil])
        try check(0, 4915, 0, 2, expected: [99,90,0,0,23,23,0,nil,nil,nil,nil,nil,nil])
        try check(9830, 0, 4, 0, expected: [nil,nil,nil,nil,nil,0,23,23,23,23,0,0,100])
    }

    func testRigidNegativeLabelOffsetsShiftTheMeasureWithoutExpanding() throws {
        let zero = LineExpansionCapacity(stretchSP: 0, shrinkSP: 0)
        let text = LineExpansionCapacity(stretchSP: 20, shrinkSP: 10)
        let items = [LineSegment(widthSP: -100, penalty: 10_000), LineSegment(widthSP: 400)]
        let result = try XCTUnwrap(TeXLineBreaker.firstPass(items, measureSP: 300, expansion: [zero, text],
                                                            stretchSteps: 4, shrinkSteps: 2))
        XCTAssertEqual(result.lines.map(\.end), [2])
        XCTAssertEqual(result.lines.map(\.badness), [0])
        for width: Int64 in [-100, 0] {
            for invalid in [LineExpansionCapacity(stretchSP: 1, shrinkSP: 0),
                            LineExpansionCapacity(stretchSP: 0, shrinkSP: 1)] {
                XCTAssertThrowsError(try TeXLineBreaker.firstPass([.init(widthSP: width)], measureSP: 300,
                    expansion: [invalid], stretchSteps: 4, shrinkSteps: 2))
            }
        }
        let balanced = [LineSegment(widthSP: -1_073_741_823, penalty: 10_000),
                        LineSegment(widthSP: 1_073_741_823)]
        XCTAssertNotNil(try TeXLineBreaker.firstPass(balanced, measureSP: 300, expansion: [zero, zero],
                                                    stretchSteps: 4, shrinkSteps: 2))
        for width: Int64 in [.min, -1_073_741_824, 1_073_741_824, .max] {
            XCTAssertThrowsError(try TeXLineBreaker.firstPass([.init(widthSP: width)], measureSP: 300,
                expansion: [zero], stretchSteps: 4, shrinkSteps: 2))
        }
    }

    func testCapacityMustFitTheSegmentAndEnabledDirection() throws {
        for (up, down, stretch, shrink) in [
            (0, 0, 0, 0), (0, 1, 1, 0), (1, 0, 0, 1), (1, 1, -1, 0),
            (1, 1, 101, 0), (1, 1, 0, 101), (1001, 1, 0, 0), (1, 501, 0, 0)
        ] {
            let limit = LineExpansionCapacity(stretchSP: Int64(stretch), shrinkSP: Int64(shrink))
            XCTAssertThrowsError(try TeXLineBreaker.firstPass([.init(widthSP: 100)], measureSP: 100,
                expansion: [limit], stretchSteps: Int64(up), shrinkSteps: Int64(down)))
        }
    }
}
