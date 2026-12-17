import XCTest
import BarenParagraph

final class ParagraphExpansionScoringTests: XCTestCase {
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
}
