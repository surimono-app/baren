import XCTest
import BarenParagraph

final class ParagraphMarginScoringTests: XCTestCase {
    // The pinned LaTeX article oracle uses cmr10, A=491521sp,
    // .=182045sp, Z=400498sp, spaceskip=3pt, rightskip=0pt plus 100pt.
    private func words(trailingZZ: Bool = false) -> [LineSegment] {
        let gap = TeXGlue(widthSP: 3 * 65536)
        let beginning = [LineSegment(widthSP: 491521), LineSegment(widthSP: 673566, leading: gap)]
        return trailingZZ ? beginning + [LineSegment(widthSP: 800996, leading: gap)] : beginning
    }

    private func settings(fill: TeXGlue) -> LineBreakSettings {
        var values = LineBreakSettings()
        values.right = TeXGlue(stretch: .init(amountSP: 100 * 65536))
        values.lastLineFill = fill
        return values
    }

    private func margins(left: Int64 = 0, right: Int64 = 0,
                         trailingZZ: Bool = false) -> [LineScoringMargin] {
        let pair = [LineScoringMargin(leftSP: left, rightSP: 0), .init(leftSP: left, rightSP: right)]
        return trailingZZ ? pair + [.init(leftSP: 0, rightSP: 0)] : pair
    }

    func testFinalRightScoreIsMaskedByEveryNonzeroParfillComponent() throws {
        let zero = [TeXGlue(), .init(stretch: .init(amountSP: 0, order: 1))]
        let nonzero: [TeXGlue] = [
            .init(stretch: .init(amountSP: 65536, order: 1)),
            .init(stretch: .init(amountSP: 65536)),
            .init(shrink: .init(amountSP: 65536)),
            .init(widthSP: 6554), .init(widthSP: -6554),
            .init(stretch: .init(amountSP: -65536, order: 1))
        ]
        for fill in zero + nonzero {
            var candidates: [LineBreakCandidate] = []
            let result = try XCTUnwrap(TeXLineBreaker.firstPass(words(), measureSP: 19 * 65536,
                settings: settings(fill: fill), scoringMargins: margins(right: 131072),
                trace: { candidates.append($0) }))
            let combined = zero.contains(fill)
            XCTAssertEqual(result.lines.map(\.end), combined ? [2] : [1, 2], "\(fill)")
            XCTAssertEqual(candidates.first { $0.start == 0 && $0.end == 2 }?.badness, combined ? 0 : nil, "\(fill)")
            if combined {
                // The selected candidate fit, but the provisional adjustment
                // deliberately still describes the unprotruded natural width.
                XCTAssertEqual(result.lines.last?.badness, 0)
                XCTAssertEqual(result.lines.last?.adjustment.stretching, false)
            }
        }
    }

    func testNegativeProtrusionAndTerminalMaskingAffectDifferentGeometries() throws {
        let measure: Int64 = 21 * 65536
        let signed = margins(right: -131072)
        let split = try XCTUnwrap(TeXLineBreaker.firstPass(words(), measureSP: measure,
            settings: settings(fill: .init()), scoringMargins: signed))
        XCTAssertEqual(split.lines.map(\.end), [1, 2])
        let standardFill = TeXGlue(stretch: .init(amountSP: 65536, order: 1))
        let masked = try XCTUnwrap(TeXLineBreaker.firstPass(words(), measureSP: measure,
            settings: settings(fill: standardFill), scoringMargins: signed))
        XCTAssertEqual(masked.lines.map(\.end), [2])
        XCTAssertEqual(masked.lines.last?.badness, 0)
        // On this winner pdfTeX still applies the negative margin in hpack:
        // one line, but overfull by 1.77782pt (116511sp).
        let packedExcess = 491521 + 673566 + 3 * 65536 + 131072 - measure
        XCTAssertEqual(packedExcess, 116511)
        XCTAssertEqual(try LineElasticity().packingBadness(shortfallSP: -packedExcess, hasNodes: true), 1_000_000)
    }

    func testNonfinalRightAndLeftBothInfluenceScoreDespiteInfiniteFill() throws {
        let fill = TeXGlue(stretch: .init(amountSP: 65536, order: 1))
        let values = settings(fill: fill)
        let input = words(trailingZZ: true), measure: Int64 = 19 * 65536
        let ordinary = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: measure, settings: values))
        XCTAssertEqual(ordinary.lines.map(\.end), [1, 2, 3])
        for edge in [margins(left: 131072, trailingZZ: true), margins(right: 131072, trailingZZ: true)] {
            let adjusted = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: measure,
                                                   settings: values, scoringMargins: edge))
            XCTAssertEqual(adjusted.lines.map(\.end), [2, 3])
        }
        let leftOnly = try XCTUnwrap(TeXLineBreaker.firstPass(words(), measureSP: measure,
            settings: values, scoringMargins: margins(left: 131072)))
        XCTAssertEqual(leftOnly.lines.map(\.end), [2])
    }

    func testAnInterwordGlueSequenceIsDiscardedTogetherAtTheChosenBreak() throws {
        let values = settings(fill: .init(stretch: .init(amountSP: 65536, order: 1)))
        let gap = TeXGlue(widthSP: 65536)
        let split = [words()[0], LineSegment(widthSP: 673566, leading: gap, additionalLeading: [gap, gap])]
        for width: Int64 in [19 * 65536, 22 * 65536] {
            let original = try XCTUnwrap(TeXLineBreaker.firstPass(words(), measureSP: width, settings: values,
                                                                 scoringMargins: margins()))
            let multi = try XCTUnwrap(TeXLineBreaker.firstPass(split, measureSP: width, settings: values,
                                                              scoringMargins: margins()))
            XCTAssertEqual(multi.lines.map(\.end), original.lines.map(\.end))
            XCTAssertEqual(multi.lines.map(\.totalDemerits), original.lines.map(\.totalDemerits))
        }
        let initial = LineSegment(widthSP: 600000, additionalLeading: [.init()])
        XCTAssertThrowsError(try TeXLineBreaker.firstPass([initial, split[1]], measureSP: 22 * 65536,
                                                         settings: values, scoringMargins: margins()))
    }

    func testInitialForbiddenPenaltyScoresTheFirstBox() throws {
        let prefix = LineSegment(widthSP: 0, penalty: 10_000, discardableAtLineStart: true)
        let input = [prefix] + words()
        let values = settings(fill: .init(stretch: .init(amountSP: 65536, order: 1)))
        let edges = [LineScoringMargin(leftSP: 0, rightSP: 0)] + margins(left: 131072)
        let adjusted = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: 19 * 65536,
                                                              settings: values, scoringMargins: edges))
        XCTAssertEqual(adjusted.lines.map(\.end), [3])
        XCTAssertFalse(LineSegment.permitsMarginBreaks([prefix]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([prefix] + input))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([prefix, words()[1]]))
        for invalid in [
            LineSegment(widthSP: 1, penalty: 10_000, discardableAtLineStart: true),
            LineSegment(widthSP: 0, penalty: 9999, discardableAtLineStart: true),
            LineSegment(widthSP: 0, leading: .init(widthSP: 1), penalty: 10_000, discardableAtLineStart: true),
            LineSegment(widthSP: 0, penalty: 10_000, hyphenWidthSP: 0, discardableAtLineStart: true)
        ] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([invalid] + words()))
        }
    }

    func testRepeatedForbiddenPenaltyHasNoBreakOrMarginOfItsOwn() throws {
        let first = LineSegment(widthSP: 491521, penalty: 10_000)
        let last = LineSegment(widthSP: 673566)
        let empty = LineSegment(widthSP: 0, penalty: 10_000, discardableAtLineStart: true)
        XCTAssertTrue(LineSegment.permitsMarginBreaks([first, empty, empty, last]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([last, empty, last]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([first, empty]))
        let spaced = LineSegment(widthSP: 0, leading: .init(widthSP: 163840), penalty: 10_000,
                                 discardableAtLineStart: true)
        XCTAssertTrue(LineSegment.permitsMarginBreaks([last, spaced, last]))
        for previous in [LineSegment(widthSP: 20, penalty: 50), LineSegment(widthSP: 20, hyphenWidthSP: 0),
                         LineSegment(widthSP: 0, discardableAtLineStart: true)] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([first, previous, spaced, last]))
        }
        // Two forced penalties cannot give an empty scoring interval.
        let forced = LineSegment(widthSP: 0, penalty: -10_000, discardableAtLineStart: true)
        XCTAssertFalse(LineSegment.permitsMarginBreaks([LineSegment(widthSP: 20, penalty: -10_000), forced, last]))
        for other in [
            LineSegment(widthSP: 1, penalty: 10_000, discardableAtLineStart: true),
            LineSegment(widthSP: 0, penalty: 9999, discardableAtLineStart: true),
            LineSegment(widthSP: 0, additionalLeading: [.init()], penalty: 10_000, discardableAtLineStart: true),
            LineSegment(widthSP: 0, penalty: 10_000, postBreakWidthSP: 0, discardableAtLineStart: true),
            LineSegment(widthSP: 0, penalty: 10_000, hyphenWidthSP: 0, discardableAtLineStart: true)
        ] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([first, other, last]))
        }
    }

    func testRunInBreakRequiresTheEntireFixedSkipAndFillSequence() throws {
        let word = LineSegment(widthSP: 491521)
        let empty = LineSegment(widthSP: 0, penalty: 10_000, discardableAtLineStart: true)
        let forced = LineSegment(widthSP: 0, additionalLeading: [.init(stretch: .init(amountSP: 65536, order: 1))],
                                 penalty: -10_000, discardableAtLineStart: true)
        func first(_ gap: TeXGlue) -> LineSegment {
            LineSegment(widthSP: 0, additionalLeading: [gap], penalty: 10_000, discardableAtLineStart: true)
        }
        let skip = TeXGlue(widthSP: 655360)
        let good = first(skip)
        for (gaps, expected) in [([TeXGlue(), skip], true), ([TeXGlue(widthSP: 1), skip], false),
                                 ([TeXGlue(), TeXGlue(), skip], false)] {
            let item = LineSegment(widthSP: 0, additionalLeading: gaps, penalty: 10_000,
                                   discardableAtLineStart: true)
            XCTAssertEqual(LineSegment.permitsMarginBreaks([word, item, empty, forced, word]), expected)
        }
        XCTAssertTrue(LineSegment.permitsMarginBreaks([word, good, empty, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, good, empty, forced]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, good, empty, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, good, good, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, good, empty, empty, forced, word]))
        for gap in [TeXGlue(), TeXGlue(widthSP: -1),
                    TeXGlue(widthSP: 1, stretch: .init(amountSP: 1)),
                    TeXGlue(widthSP: 1, shrink: .init(amountSP: 1))] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([word, first(gap), empty, forced, word]))
        }
    }

    func testAdjustmentBeforeNewlineRequiresNonDiscardableMaterialAndAnEmptyPenalty() {
        let word = LineSegment(widthSP: 491521)
        let space = TeXGlue(widthSP: 163840, stretch: .init(amountSP: 81920), shrink: .init(amountSP: 54613))
        let adjustment = LineSegment(widthSP: 0, leading: space, penalty: 10_000)
        let empty = LineSegment(widthSP: 0, penalty: 10_000, discardableAtLineStart: true)
        let fill = TeXGlue(stretch: .init(amountSP: 65536, order: 1))
        let forced = LineSegment(widthSP: 0, additionalLeading: [fill], penalty: -10_000, discardableAtLineStart: true)
        XCTAssertTrue(LineSegment.permitsMarginBreaks([word, adjustment, empty, forced, word]))
        for other in [LineSegment(widthSP: 1, leading: space, penalty: 10_000),
                      LineSegment(widthSP: 0, leading: space, penalty: 10_000, postBreakWidthSP: 0),
                      LineSegment(widthSP: 0, leading: space, penalty: 10_000, discardableAtLineStart: true),
                      LineSegment(widthSP: 0, leading: space, additionalLeading: [fill], penalty: 10_000),
                      LineSegment(widthSP: 0, penalty: 10_000)] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([word, other, empty, forced, word]))
        }
        XCTAssertFalse(LineSegment.permitsMarginBreaks([adjustment, empty, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, adjustment, empty, forced]))
        // The ordinary penalty check rejects this second interword space.
        let extra = LineSegment(widthSP: 0, leading: space, penalty: 10_000, discardableAtLineStart: true)
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, adjustment, extra, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, adjustment, empty, empty, forced, word]))
    }

    func testPairedSpacesRequireAFinalZeroWidthMarker() {
        let word = LineSegment(widthSP: 200_000), end = LineSegment(widthSP: 0)
        let gap = TeXGlue(widthSP: 203_160, stretch: .init(amountSP: 294_909), shrink: .init(amountSP: 13_106))
        func penalty(_ glue: TeXGlue, _ other: [TeXGlue], _ cost: Int64 = 10_000) -> LineSegment {
            LineSegment(widthSP: 0, leading: glue, additionalLeading: other,
                        penalty: cost, discardableAtLineStart: true)
        }
        let pair = penalty(gap, [gap])
        XCTAssertTrue(LineSegment.permitsMarginBreaks([word, pair, end]))
        for suffix in [[pair], [pair, word], [pair, end, word], [pair, LineSegment(widthSP: 0, leading: gap)],
                       [penalty(gap, [gap, gap]), end], [penalty(gap, [TeXGlue()]), end],
                       [penalty(gap, [gap], 9_999), end], [penalty(.init(), [.init()]), end]] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([word] + suffix))
        }
        XCTAssertFalse(LineSegment.permitsMarginBreaks([pair, end]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([LineSegment(widthSP: 1, penalty: 10_000), pair, end]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, pair, pair, end]))
    }

    func testDiscardedSpaceNeedsACompletePairOfForcedNewlines() {
        let word = LineSegment(widthSP: 491521, penalty: 10_000)
        let space = TeXGlue(widthSP: 163840, stretch: .init(amountSP: 81920), shrink: .init(amountSP: 54613))
        let gap = LineSegment(widthSP: 0, leading: space, penalty: 10_000, discardableAtLineStart: true)
        let empty = LineSegment(widthSP: 0, penalty: 10_000, discardableAtLineStart: true)
        let fill = TeXGlue(stretch: .init(amountSP: 65536, order: 1))
        let forced = LineSegment(widthSP: 0, additionalLeading: [fill], penalty: -10_000, discardableAtLineStart: true)
        XCTAssertTrue(LineSegment.permitsMarginBreaks([word, forced, gap, empty, forced, word]))
        XCTAssertTrue(LineSegment.permitsMarginBreaks([word, forced, empty, empty, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, gap, empty, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, forced, gap, empty, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, forced, gap, forced, word]))
        XCTAssertFalse(LineSegment.permitsMarginBreaks([word, forced, gap, empty, forced]))
        for other in [LineSegment(widthSP: 1, leading: space, penalty: 10_000, discardableAtLineStart: true),
                      LineSegment(widthSP: 0, leading: space, penalty: 0, discardableAtLineStart: true),
                      LineSegment(widthSP: 0, leading: space, additionalLeading: [fill], penalty: 10_000,
                                  discardableAtLineStart: true)] {
            XCTAssertFalse(LineSegment.permitsMarginBreaks([word, forced, other, empty, forced, word]))
        }
    }

    func testNeutralScoringMatchesExistingPassAndUnsupportedInputStops() throws {
        let input = words(), measure: Int64 = 19 * 65536
        let values = settings(fill: .init(stretch: .init(amountSP: 65536, order: 1)))
        let original = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: measure, settings: values))
        let zero = try XCTUnwrap(TeXLineBreaker.firstPass(input, measureSP: measure,
                                                          settings: values, scoringMargins: margins()))
        XCTAssertEqual(original.lines.map(\.end), zero.lines.map(\.end))
        XCTAssertEqual(original.lines.map(\.badness), zero.lines.map(\.badness))
        XCTAssertEqual(original.lines.map(\.totalDemerits), zero.lines.map(\.totalDemerits))
        let nonplain = [
            LineSegment(widthSP: 600000, hyphenWidthSP: 200000),
            .init(widthSP: 600000, penalty: -10_000),
            .init(widthSP: 600000, discardableAtLineStart: true)
        ]
        for item in nonplain {
            XCTAssertThrowsError(try TeXLineBreaker.firstPass([input[0], item],
                                  measureSP: measure, scoringMargins: margins())) {
                XCTAssertEqual($0 as? ParagraphBreakError, .inputOutsideProfile)
            }
        }
        XCTAssertThrowsError(try TeXLineBreaker.firstPass(input, measureSP: measure, scoringMargins: []))
        var settings = LineBreakSettings()
        settings.pretolerance = -1
        XCTAssertNil(try TeXLineBreaker.firstPass(input, measureSP: measure,
                                                  settings: settings, scoringMargins: margins(right: 131072)))
    }
}
