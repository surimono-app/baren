import BarenParagraph
@testable import BarenLuaBridge
import XCTest

// LuaHBTeX 1.18, LuaTeX-ja 2025-02-08, 10 pt A4, no indent.
// Origins are measured in sp before conversion to PDF drawing commands.
// The tests supply the advances directly. They need no installed fonts.
final class JapaneseParagraphTests: XCTestCase {
    private typealias P = LuaJapaneseParagraph

    private func glyphs(_ text: String, _ profile: P.Profile) -> [P.Glyph] {
        text.unicodeScalars.map { _ in P.Glyph(id: 1, advanceSP: profile.emSP) }
    }

    private func layout(_ text: String, _ profile: P.Profile, _ width: Int64? = nil) throws -> P.Paragraph {
        try P.layout(text, glyphs: glyphs(text, profile), measureSP: width ?? profile.textWidthSP, profile: profile)
    }

    func testFullCellsAndParagraphFill() throws {
        let p = try layout("小鳥が庭を歩く", .ltjsarticle, 2_424_080)
        XCTAssertEqual(p.pass, .first)
        XCTAssertEqual(p.lines.map(\.range), [0..<4, 4..<7])
        XCTAssertEqual(p.lines.map(\.naturalSP), [2_424_080, 1_818_060])
        XCTAssertEqual(p.lines.map(\.setSP), [2_424_080, 1_818_060])
        XCTAssertEqual(p.lines.map(\.advanceSP), [2_424_080, 2_424_080])
        XCTAssertEqual(p.lines.map(\.glyphOriginsSP), [[0, 606_020, 1_212_040, 1_818_060], [0, 606_020, 1_212_040]])
    }

    func testOpeningBracketAndMiddleDotHaveNegativeOffsets() throws {
        let bracket = try XCTUnwrap(layout("「漢", .jlreq).lines.first)
        XCTAssertEqual(bracket.glyphOriginsSP, [-327_680, 327_680])
        XCTAssertEqual(bracket.naturalSP, 983_040)
        XCTAssertEqual(bracket.advanceSP, 28_835_848) // Float glue_set rounds up by one sp.
        let dot = try XCTUnwrap(layout("・「", .jlreq).lines.first)
        XCTAssertEqual(dot.glyphOriginsSP, [-163_840, 163_840])
        XCTAssertEqual(dot.naturalSP, 819_200)
        let stop = try XCTUnwrap(layout("。・", .jlreq).lines.first)
        XCTAssertEqual(stop.glyphOriginsSP, [0, 655_360])
        XCTAssertEqual(stop.naturalSP, 1_146_880)
    }

    func testCumulativeRoundingWithinALine() throws {
        let p = try layout("ジュースを一杯。", .ltjsarticle, 2_424_081)
        XCTAssertEqual(p.lines.map(\.range), [0..<4, 4..<8])
        XCTAssertEqual(p.lines.map(\.naturalSP), [2_424_080, 2_121_070])
        XCTAssertEqual(p.lines[0].glyphOriginsSP, [0, 606_020, 1_212_041, 1_818_061])
        XCTAssertEqual(p.lines[1].glyphOriginsSP, [0, 606_020, 1_212_040, 1_818_060])
    }

    func testBreakScoresIncludeWidowPenaltyBeforeFinalPunctuation() throws {
        let p = try layout("靴に土がついた。", .jlreq, 4_587_520)
        XCTAssertEqual(p.pass, .first)
        XCTAssertEqual(p.lines.map(\.range), [0..<6, 6..<8])
        XCTAssertEqual(p.lines.map(\.demerits), [253_721, 253_821])
        XCTAssertEqual(p.lines[0].glyphOriginsSP, [0, 786_432, 1_572_864, 2_359_296, 3_145_728, 3_932_160])
        XCTAssertEqual(p.lines[1].naturalSP, 983_040)
    }

    func testSecondPassAndEmergencyStretch() throws {
        let ordinary = try layout("月灯りが細い。", .ltjsarticle, 3_333_110)
        XCTAssertEqual(ordinary.pass, .hyphenated)
        XCTAssertEqual(ordinary.lines.map(\.range), [0..<5, 5..<7])
        XCTAssertEqual(ordinary.lines[0].glyphOriginsSP, [0, 681_773, 1_363_545, 2_045_318, 2_727_090])
        let emergency = try layout("水色のふうせん。", .ltjsarticle, 4_242_140)
        XCTAssertEqual(emergency.pass, .emergency)
        XCTAssertEqual(emergency.lines.map(\.range), [0..<5, 5..<8])
        XCTAssertEqual(emergency.lines[0].glyphOriginsSP, [0, 909_030, 1_818_060, 2_727_090, 3_636_120])
    }

    func testPriorityAdjustmentAfterBreakSelection() throws {
        let p = try layout("さあ！扉を開ける。", .jlreq, 3_276_693)
        XCTAssertEqual(p.pass, .emergency)
        XCTAssertEqual(p.lines.map(\.range), [0..<4, 4..<9])
        XCTAssertEqual(p.lines.map(\.naturalSP), [2_621_440, 2_949_120])
        XCTAssertEqual(p.lines.map(\.setSP), [3_276_693, 3_276_693])
        XCTAssertEqual(p.lines[0].glyphOriginsSP, [0, 982_987, 1_638_347, 2_621_333])
        XCTAssertEqual(p.lines[1].glyphOriginsSP, [0, 764_551, 1_529_102, 2_293_653, 2_949_013])
    }

    func testFinalPunctuationSwitchesFromStretchToShrink() throws {
        let small = try XCTUnwrap(layout("漢、字。", .jlreq, 2_402_986).lines.first)
        let large = try XCTUnwrap(layout("漢、字。", .jlreq, 2_402_987).lines.first)
        XCTAssertEqual(small.naturalSP, 2_293_760)
        XCTAssertEqual(small.setSP, 2_402_986)
        XCTAssertEqual(small.glyphOriginsSP, [0, 655_360, 1_419_946, 2_075_306])
        XCTAssertEqual(large.naturalSP, 2_621_440)
        XCTAssertEqual(large.setSP, 2_402_987)
        XCTAssertEqual(large.glyphOriginsSP, [0, 655_360, 1_092_267, 1_747_627])
    }

    func testTightMeasureCanBreakOnBothSidesOfADiscardedKern() throws {
        let p = try layout("漢、字。", .jlreq, 983_039)
        XCTAssertEqual(p.pass, .emergency)
        XCTAssertEqual(p.lines.map(\.range), [0..<2, 2..<2, 2..<4])
        XCTAssertEqual(p.lines.map(\.advanceSP), [983_040, 0, 983_040])
        XCTAssertEqual(p.lines.map(\.glyphOriginsSP), [[0, 655_360], [], [0, 655_360]])
        XCTAssertEqual(p.lines.map(\.badness), [10_001, 16, 10_001])
        let exact = try layout("漢、字。", .jlreq, 983_040)
        XCTAssertEqual(exact.pass, .first)
        XCTAssertEqual(exact.lines.map(\.range), [0..<2, 2..<4])
        XCTAssertEqual(exact.lines.map(\.advanceSP), [983_040, 983_040])
        let plusOne = try layout("漢、字。", .jlreq, 983_041)
        XCTAssertEqual(plusOne.lines.map(\.advanceSP), [983_040, 1_310_720])
    }

    func testShapedRomanAdvancesAndBothMixedBoundaries() throws {
        for profile in [P.Profile.ltjsarticle, .jlreq] {
            // Latin Modern Roman 10, AV with horizontal kerning already applied.
            let advances = [profile.emSP, 418_775, 491_520, profile.emSP]
            let glyphs = advances.map { P.Glyph(id: 1, advanceSP: $0) }
            let p = try P.layout("漢AV漢", glyphs: glyphs, measureSP: 15_000_000, profile: profile)
            let line = try XCTUnwrap(p.lines.first)
            XCTAssertEqual(line.range, 0..<4)
            if profile == .ltjsarticle {
                XCTAssertEqual(line.glyphOriginsSP, [0, 769_860, 1_188_635, 1_843_995])
                XCTAssertEqual(line.naturalSP, 2_450_015)
            } else {
                XCTAssertEqual(line.glyphOriginsSP, [0, 819_200, 1_237_975, 1_893_335])
                XCTAssertEqual(line.naturalSP, 2_548_695)
            }
        }
    }

    func testShrinkPriorityAroundLatinAndPunctuation() throws {
        // At 3,112,960 sp the comma supplies all the shrink. One sp
        // below that width both Latin boundaries participate. Check
        // the rounded origins as well as the sum of the movements.
        let rows: [(String, Int64, [Int64])] = [
            ("漢A漢、漢", 3_112_960, [0, 819_200, 1_474_560, 2_129_920, 2_457_600]),
            ("漢A漢、漢", 3_112_959, [0, 819_199, 1_474_558, 2_129_918, 2_457_599]),
            ("漢A漢・っ", 2_949_120, [0, 737_280, 1_310_720, 1_802_240, 2_293_760]),
            ("漢A漢、漢！？", 4_341_760, [0, 778_240, 1_392_640, 2_048_000, 2_375_680, 3_031_040, 3_686_400]),
            ("漢A漢、A漢", 3_686_400, [0, 791_893, 1_419_946, 2_075_306, 2_402_987, 3_031_040]),
        ]
        for (text, measure, expected) in rows {
            let glyphs = text.unicodeScalars.map { P.Glyph(id: 1, advanceSP: $0 == "A" ? 491_520 : 655_360) }
            let paragraph = try P.layout(text, glyphs: glyphs, measureSP: measure, profile: .jlreq)
            XCTAssertEqual(paragraph.lines.count, 1, text)
            let line = try XCTUnwrap(paragraph.lines.first)
            XCTAssertEqual(line.glyphOriginsSP, expected, text)
            XCTAssertEqual(line.setSP, measure, text)
        }
    }

    private var hyphen: P.Glyph { P.Glyph(id: 64, advanceSP: 218_235) }

    private func candidates(_ text: String, _ profile: P.Profile = .ltjsarticle,
                            left: Int = 2, right: Int = 3, uppercase: Bool = true,
                            codes: [UInt8: UInt8] = [:], exceptions: Bool = true) throws -> [Int] {
        try P.englishHyphens(in: text, profile: profile, uppercaseInitial: uppercase,
                            leftMinimum: left, rightMinimum: right, lowercaseCodes: codes,
                            useExceptions: exceptions) { _ in (491_520, hyphen) }.map(\.after)
    }

    func testEnglishCandidatesUseParagraphScalarOffsets() throws {
        let text = "漢PHOTOGRAPHIC1EXTRAVAGANT2ROTATION字"
        for profile: P.Profile in [.ltjsarticle, .jlreq] {
            XCTAssertEqual(try candidates(text, profile), [4, 6, 16, 20, 21, 28, 30])
            XCTAssertEqual(try candidates(text, profile, uppercase: false), [])
            XCTAssertEqual(try candidates("漢PHOTOGRAPHIC字", profile, codes: [79: 0]), [])
            XCTAssertEqual(try candidates("漢PHOTOGRAPHIC字", profile, codes: [80: 0]), [4])
            XCTAssertEqual(try candidates("漢EXTRAVAGANT字", profile, codes: [65: 101]), [3, 8, 9])
            XCTAssertEqual(try candidates("漢INTERNATIONALIZATION字", profile,
                                          left: 4, right: 5), [6, 8, 12, 14])
            XCTAssertEqual(try candidates("漢12345字", profile), [])
        }
    }

    func testLuaWordLengthGatePrecedesUnfilteredExceptions() throws {
        XCTAssertEqual(try candidates("ADOBE"), [3])
        XCTAssertEqual(try candidates("ADOBE", left: 3), [])
        XCTAssertEqual(try candidates("ADOBE", .jlreq), [])
        XCTAssertEqual(try candidates("ADOBE", exceptions: false), [])
        XCTAssertEqual(try candidates("POSTSCRIPT"), [4])
        XCTAssertEqual(try candidates("GHOSTSCRIPT"), [5])
        XCTAssertEqual(try candidates("MANUSCRIPT"), [3, 4])
        XCTAssertEqual(try candidates("PHENOMENOLOGICAL"), [3, 6, 7, 9, 12, 13])
        XCTAssertEqual(try candidates("PHENOMENOLOGICAL", .jlreq), [3, 9, 12, 13])
        XCTAssertEqual(try candidates("ASSOCIATE", left: 4), [2, 4])
        XCTAssertEqual(try candidates("ASSOCIATE", exceptions: false), [2, 4, 6])
        XCTAssertEqual(try candidates("PROJECT"), [])
        XCTAssertEqual(try candidates("PROJECT", exceptions: false), [3])
        XCTAssertEqual(TeXHyphenator.americanEnglish.positions(in: "ASSOCIATE", leftMinimum: 4), [4])
    }

    func testLuaWordBeyondTheClassicTeXLimit() throws {
        let text = String(String(repeating: "INTERNATIONALIZATION", count: 410).prefix(8_192))
        let offsets = try candidates(text)
        XCTAssertEqual(offsets.count, 2_866)
        XCTAssertEqual(offsets.last, 8_187)
        XCTAssertEqual(TeXHyphenator.americanEnglish.positions(in: text), [])
        XCTAssertThrowsError(try candidates(text + "A")) { XCTAssertEqual($0 as? P.Failure, .outsideProfile) }
    }

    func testClassicWordLimitIsIndependentOfLuaMatching() throws {
        let letters = String(repeating: "EXTRAVAGANT", count: 6)
        let words = [String(letters.prefix(63)), String(letters.prefix(64))]
        let offsets = [2, 6, 7, 10, 13, 17, 18, 21, 24, 28, 29, 32, 35, 39, 40, 43, 46, 50, 51, 54, 57]
        XCTAssertEqual(TeXHyphenator.americanEnglish.positions(in: words[0]), offsets)
        XCTAssertEqual(TeXHyphenator.americanEnglish.positions(in: words[1]), [])
        XCTAssertEqual(try candidates(words[0]), offsets)
        XCTAssertEqual(try candidates(words[1]), offsets + [61])
    }

    func testEnglishCandidatesRespectRemappingAndShaperErrors() throws {
        XCTAssertEqual(try candidates("XDOBE", codes: [88: 97]), [3])
        XCTAssertEqual(try candidates("ADOBE", codes: [65: 120]), [])
        enum ShapeError: Error { case missingFace }
        var seen: [Int] = []
        XCTAssertThrowsError(try P.englishHyphens(in: "漢ROTATION字", profile: .ltjsarticle) { after in
            seen.append(after)
            if after == 5 { throw ShapeError.missingFace }
            return (509_870, hyphen)
        }) { XCTAssertEqual($0 as? ShapeError, .missingFace) }
        XCTAssertEqual(seen, [3, 5])
        XCTAssertEqual(try candidates("漢ROTATION字"), [3, 5])
    }

    func testArticleExceptionSuppliesTheSelectedLineEnd() throws {
        let title = "漢ADOBE字"
        let profile = P.Profile.ltjsarticle
        let widths: [Int64] = [profile.emSP, 491_520, 500_695, 509_870, 463_995, 446_300, profile.emSP]
        let input = widths.map { P.Glyph(id: 1, advanceSP: $0) }
        let cuts = try P.englishHyphens(in: title, profile: profile) { _ in (509_870, hyphen) }
        XCTAssertEqual(cuts.map(\.after), [4])
        let narrow = try P.layout(title, glyphs: input, measureSP: 38 * 65_536, profile: profile, hyphens: cuts)
        XCTAssertEqual(narrow.lines.map(\.range), [0..<4, 4..<7])
        let first = try XCTUnwrap(narrow.lines.first)
        XCTAssertEqual(first.glyphOriginsSP, [0, 770_048, 1_261_568, 1_762_263])
        XCTAssertEqual(first.setSP - (try XCTUnwrap(first.hyphen)).advanceSP, 2_272_133)
        let wide = try P.layout(title, glyphs: input, measureSP: 70 * 65_536, profile: profile, hyphens: cuts)
        XCTAssertEqual(wide.lines.map(\.range), [0..<7])
        XCTAssertNil(wide.lines.first?.hyphen)
    }

    func testInvalidEnglishSettingsAndShaping() throws {
        for value in [Int.min, 0, 64, Int.max] {
            XCTAssertThrowsError(try candidates("ROTATION", left: value)) {
                XCTAssertEqual($0 as? P.Failure, .outsideProfile)
            }
            XCTAssertThrowsError(try candidates("ROTATION", right: value)) {
                XCTAssertEqual($0 as? P.Failure, .outsideProfile)
            }
        }
        XCTAssertThrowsError(try candidates("ROTATION", codes: [65: 65])) {
            XCTAssertEqual($0 as? P.Failure, .outsideProfile)
        }
        XCTAssertThrowsError(try candidates("ROTATION", codes: [97: 97])) {
            XCTAssertEqual($0 as? P.Failure, .outsideProfile)
        }
        XCTAssertThrowsError(try candidates("")) {
            XCTAssertEqual($0 as? P.Failure, .outsideProfile)
        }
        for (advance, id, width): (Int64, UInt16, Int64) in [
            (0, 1, 100), (1_310_721, 1, 100), (1, 0, 100), (1, 1, 0), (1, 1, 1_310_721)
        ] {
            XCTAssertThrowsError(try P.englishHyphens(in: "ROTATION", profile: .jlreq) { _ in
                (advance, P.Glyph(id: id, advanceSP: width))
            }) { XCTAssertEqual($0 as? P.Failure, .invalidGlyph) }
        }
    }

    func testEnglishCandidateShapingIsCancellableAndCanBeRetried() async throws {
        let task = Task.detached {
            try P.englishHyphens(in: "漢ROTATION字", profile: .jlreq) { after in
                XCTAssertEqual(after, 3)
                withUnsafeCurrentTask { $0?.cancel() }
                return (509_870, P.Glyph(id: 64, advanceSP: 218_235))
            }
        }
        do {
            _ = try await task.value
            XCTFail("Candidate search ignored cancellation")
        } catch is CancellationError { }
        XCTAssertEqual(try candidates("漢ROTATION字", .jlreq), [3, 5])
    }

    func testPatternBoundariesFeedTheLineBreaker() throws {
        let title = "漢ROTATION字"
        let widths: [Int64] = [655_360, 463_995, 509_870, 418_775, 437_125,
                               473_170, 236_585, 509_870, 491_520, 655_360]
        let input = widths.map { P.Glyph(id: 1, advanceSP: $0) }
        let cuts = try P.englishHyphens(in: title, profile: .jlreq) { after in
            (after == 5 ? 491_520 : 509_870, hyphen)
        }
        XCTAssertEqual(cuts.map(\.after), [3, 5])
        let result = try P.layout(title, glyphs: input, measureSP: 70 * 65_536,
                                  profile: .jlreq, hyphens: cuts)
        XCTAssertEqual(result.lines.map(\.range), [0..<5, 5..<10])
        let first = try XCTUnwrap(result.lines.first)
        XCTAssertEqual(first.setSP - (try XCTUnwrap(first.hyphen)).advanceSP, 4_369_285)
    }

    func testBreakingInsideAKernedWordReplacesOnlyTheCrossingAdvance() throws {
        for profile: P.Profile in [.ltjsarticle, .jlreq] {
            let em = profile.emSP
            // R-O, T-A, A-T have already been kerned.
            let widths: [Int64] = [em, 463_995, 509_870, 418_775, 437_125, 473_170, 236_585, 509_870, 491_520, em]
            let input = widths.map { P.Glyph(id: 1, advanceSP: $0) }
            let cuts: [P.Hyphen] = [.init(after: 3, precedingAdvanceSP: 509_870, glyph: hyphen),
                                    .init(after: 5, precedingAdvanceSP: 491_520, glyph: hyphen)]
            let title = "漢ROTATION字"
            let wide = try P.layout(title, glyphs: input, measureSP: profile.textWidthSP, profile: profile, hyphens: cuts)
            XCTAssertEqual(wide.pass, .first)
            let whole = try XCTUnwrap(wide.lines.first)
            XCTAssertNil(whole.hyphen)
            XCTAssertEqual(whole.range, 0..<10)
            XCTAssertEqual(whole.glyphOriginsSP[5] - whole.glyphOriginsSP[4], 437_125)
            let narrow = try P.layout(title, glyphs: input, measureSP: 70 * 65_536, profile: profile, hyphens: cuts)
            XCTAssertEqual(narrow.pass, .emergency)
            XCTAssertEqual(narrow.lines.map(\.range), [0..<5, 5..<10])
            let line = try XCTUnwrap(narrow.lines.first)
            let inserted = try XCTUnwrap(line.hyphen)
            XCTAssertEqual(inserted.id, 64)
            XCTAssertEqual(inserted.advanceSP, 218_235)
            XCTAssertEqual(line.glyphOriginsSP, [0, 2_485_125, 2_949_120, 3_458_990, 3_877_765])
            XCTAssertEqual(line.setSP - inserted.advanceSP, 4_369_285)
            XCTAssertEqual(narrow.lines.last?.glyphOriginsSP, [0, 473_170, 709_755, 1_219_625, 1_874_985])
            XCTAssertNil(narrow.lines.last?.hyphen)
            let disabled = try P.layout(title, glyphs: input, measureSP: 70 * 65_536, profile: profile)
            XCTAssertTrue(disabled.lines.allSatisfy { $0.hyphen == nil })
        }
    }

    func testAdjacentBreaksKeepTheNeighboringKerns() throws {
        let widths: [Int64] = [655_360, 446_300, 491_520, 473_170, 482_345, 418_775,
                               418_775, 473_170, 514_458, 491_520, 491_520, 473_170, 655_360]
        let cuts = [3, 7, 8].map { P.Hyphen(after: $0, precedingAdvanceSP: 491_520, glyph: hyphen) }
        let input = widths.map { P.Glyph(id: 1, advanceSP: $0) }
        for (pt, end, natural) in [(62, 7, 3_841_065), (70, 8, 4_259_840)] {
            let p = try P.layout("漢EXTRAVAGANT字", glyphs: input, measureSP: Int64(pt * 65_536),
                                 profile: .jlreq, hyphens: cuts)
            XCTAssertEqual(p.lines.map(\.range), [0..<end, end..<13])
            let first = try XCTUnwrap(p.lines.first)
            XCTAssertEqual(first.naturalSP, Int64(natural))
            XCTAssertEqual(first.hyphen?.id, 64)
            XCTAssertEqual(first.setSP - (try XCTUnwrap(first.glyphOriginsSP.last)), 491_520 + 218_235)
            let next = try XCTUnwrap(p.lines.last)
            XCTAssertEqual(next.glyphOriginsSP[1], widths[end])
        }
    }

    func testSuccessiveHyphenatedLinesCountOnlySourceScalars() throws {
        let word: [Int64] = [236_585, 491_520, 500_695, 236_585, 491_520, 236_585, 364_380,
                             236_585, 463_995, 236_585, 409_600, 236_585, 473_170, 491_520]
        let text = "漢INDIVISIBILITY字INDIVISIBILITY文"
        for profile: P.Profile in [.ltjsarticle, .jlreq] {
            let widths = [profile.emSP] + word + [profile.emSP] + word + [profile.emSP]
            let cuts = [3, 5, 8, 9, 12, 18, 20, 23, 24, 27].map {
                P.Hyphen(after: $0, precedingAdvanceSP: widths[$0 - 1], glyph: hyphen)
            }
            let result = try P.layout(text, glyphs: widths.map { P.Glyph(id: 1, advanceSP: $0) },
                                      measureSP: 76 * 65_536, profile: profile, hyphens: cuts)
            XCTAssertEqual(result.pass, .hyphenated)
            XCTAssertEqual(result.lines.map(\.range), [0..<12, 12..<23, 23..<31])
            XCTAssertEqual(result.lines.map { $0.hyphen?.id }, [64, 64, nil])
            XCTAssertEqual(result.lines.map { $0.glyphOriginsSP.count }, [12, 11, 8])
            XCTAssertEqual(result.lines.prefix(2).map(\.setSP), [4_980_736, 4_980_736])
        }
    }

    func testZeroAndNegativeHyphenCorrectionsStillScoreConsecutiveAndFinalBreaks() throws {
        let letter = P.Glyph(id: 1, advanceSP: 400_000)
        let mark = P.Glyph(id: 64, advanceSP: 100_000)
        for before: Int64 in [300_000, 200_000] {
            let width = 400_000 + before + mark.advanceSP
            let cuts = [2, 4].map { P.Hyphen(after: $0, precedingAdvanceSP: before, glyph: mark) }
            let p = try P.layout("ABCDE", glyphs: Array(repeating: letter, count: 5),
                                 measureSP: width, profile: .jlreq, hyphens: cuts)
            XCTAssertEqual(p.lines.map(\.range), [0..<2, 2..<4, 4..<5])
            XCTAssertEqual(p.lines.map(\.setSP), [width, width, 400_000])
            XCTAssertEqual(p.lines.map(\.badness), [0, 0, 0])
            // Each exact line costs 10². Each chosen hyphen adds 50²,
            // consecutive hyphens add 10,000 and the final pair adds 5,000.
            XCTAssertEqual(p.lines.map(\.demerits), [2_600, 15_200, 20_300])
            for line in p.lines.prefix(2) {
                XCTAssertEqual(line.glyphOriginsSP, [0, 400_000])
                let hyphen = try XCTUnwrap(line.hyphen)
                XCTAssertEqual(hyphen.id, 64)
                XCTAssertEqual(line.setSP - hyphen.advanceSP, 400_000 + before)
            }
            XCTAssertNil(p.lines.last?.hyphen)
        }
    }

    func testCandidateAtEveryBoundaryPreservesTheSegmentLimitAndCancellation() async throws {
        let letter = P.Glyph(id: 1, advanceSP: 400_000)
        let mark = P.Glyph(id: 64, advanceSP: 1)
        let cuts = (1...8_192).map { P.Hyphen(after: $0, precedingAdvanceSP: 399_999, glyph: mark) }
        @Sendable func run(_ count: Int) throws -> P.Paragraph {
            try P.layout(String(repeating: "R", count: count), glyphs: Array(repeating: letter, count: count),
                         measureSP: 8_000_000, profile: .jlreq, hyphens: Array(cuts.prefix(count - 1)))
        }
        expect(.outsideProfile) { try run(8_193) }
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try run(8_192)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled layout returned")
        } catch is CancellationError { }
        let result = try run(8_192)
        XCTAssertEqual(result.lines.flatMap(\.range), Array(0..<8_192))
        XCTAssertEqual(result.lines.first?.range, 0..<20)
        XCTAssertEqual(result.lines.first?.hyphen?.id, 64)
        var body = P.Body(.jlreq)
        let rows = try body.place(result, newPage: true, gap: 90_000)
        XCTAssertEqual(rows.first?.page, 1)
    }

    func testHyphenPositionsAreOrderedBoundariesInsideCapitalWords() throws {
        let text = "漢AB7CDE字"
        let input = glyphs(text, .jlreq)
        func cuts(_ positions: [Int]) throws -> P.Paragraph {
            let choices = positions.map { P.Hyphen(after: $0, precedingAdvanceSP: 655_360, glyph: hyphen) }
            return try P.layout(text, glyphs: input, measureSP: 600_000, profile: .jlreq, hyphens: choices)
        }
        XCTAssertNoThrow(try cuts([2, 5, 6]))
        for positions in [[Int.min], [0], [1], [3], [4], [7], [8], [Int.max], [5, 5], [6, 2],
                          [2, 6, 5], Array(repeating: 2, count: input.count)] {
            XCTAssertThrowsError(try cuts(positions)) {
                guard case P.Failure.outsideProfile = $0 else { return XCTFail("\(positions) \($0)") }
            }
        }
    }

    func testHyphensAreCheckedEvenWhenTheFirstPassFits() throws {
        let word = glyphs("AA", .jlreq)
        func check(_ width: Int64, _ id: UInt16 = 64, _ preceding: Int64 = 655_360) throws {
            let cut = P.Hyphen(after: 1, precedingAdvanceSP: preceding, glyph: .init(id: id, advanceSP: width))
            let p = try P.layout("AA", glyphs: word, measureSP: 5_000_000, profile: .jlreq, hyphens: [cut])
            XCTAssertEqual(p.pass, .first)
            XCTAssertNil(p.lines.first?.hyphen)
        }
        for value: Int64 in [.min, -1, 0, 1_310_721, .max] {
            XCTAssertThrowsError(try check(value)) { XCTAssertEqual($0 as? P.Failure, .invalidGlyph) }
            XCTAssertThrowsError(try check(218_235, 64, value)) {
                XCTAssertEqual($0 as? P.Failure, .invalidGlyph)
            }
        }
        XCTAssertThrowsError(try check(218_235, 0)) { XCTAssertEqual($0 as? P.Failure, .invalidGlyph) }
        try check(1_310_720, 64, 1_310_720)
        try check(1, 64, 1)
    }

    func testCancelledPageBreakCanBeRetried() async throws {
        let first = try layout("漢字", .jlreq)
        let next = try layout("漢字の続き", .jlreq, 3 * 655_360)
        var control = P.Body(.jlreq)
        _ = try control.place(first)
        let state = control
        let cancelled = Task.detached {
            var copy = state
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try copy.place(next, newPage: true)
                XCTFail("Page break completed after cancellation")
            } catch is CancellationError { }
            return copy
        }
        var retry = try await cancelled.value
        let expected = try control.place(next, newPage: true)
        let actual = try retry.place(next, newPage: true)
        XCTAssertEqual(actual.map(\.page), expected.map(\.page))
        XCTAssertEqual(actual.map(\.xSP), expected.map(\.xSP))
        XCTAssertEqual(actual.map(\.ySP), expected.map(\.ySP))
        XCTAssertEqual(try retry.place(first).map(\.ySP), try control.place(first).map(\.ySP))
    }

    func testDiscardableVerticalSpaceAtPageHead() throws {
        for profile in [P.Profile.ltjsarticle, .jlreq] {
            var body = P.Body(profile)
            let p = try layout("庭", profile)
            let first = try XCTUnwrap(body.place(p, gap: 65_536).first)
            XCTAssertEqual(first.page, 1)
            XCTAssertEqual(first.xSP, profile == .ltjsarticle ? 4_731_648 : 5_161_214)
            XCTAssertEqual(first.ySP, profile == .ltjsarticle ? 47_157_964 : 47_495_477)
            let second = try XCTUnwrap(body.place(p, gap: 65_536).first)
            XCTAssertEqual(second.page, 1)
            XCTAssertEqual(first.ySP - second.ySP, 65_536 + (profile == .ltjsarticle ? 1_048_576 : 1_114_112))
            let next = try XCTUnwrap(body.place(p, newPage: true, gap: 65_536).first)
            XCTAssertEqual(next.page, 2)
            XCTAssertEqual(next.ySP, first.ySP)
        }
    }

    func testBaselineAtLowerEdgeAndOneScaledPointBeyond() throws {
        let cases: [(P.Profile, Int, Int64, Int64, Int64)] = [
            (.ltjsarticle, 38, 1_055_130, 6_256_946, 47_157_964),
            (.jlreq, 35, 1_114_119, 7_387_438, 47_495_477)
        ]
        for (profile, rows, gap, edge, top) in cases {
            let p = try layout("庭", profile)
            let two = try layout("庭の若葉", profile, 2 * profile.emSP)
            XCTAssertEqual(two.lines.count, 2)
            var prior = P.Body(profile)
            for _ in 0..<rows { _ = try prior.place(p) }
            for delta: Int64 in [-1, 0, 1] {
                var body = prior
                let placed = try body.place(two, gap: gap + delta)
                XCTAssertEqual(placed.map(\.page), delta > 0 ? [2, 2] : [1, 2])
                XCTAssertEqual(placed[0].ySP, delta > 0 ? top : edge - delta)
                if delta <= 0 { XCTAssertEqual(placed[1].ySP, top) }
            }
        }
    }

    func testInvalidPageInputLeavesCursorUnchanged() throws {
        var body = P.Body(.ltjsarticle)
        let p = try layout("庭", .ltjsarticle)
        _ = try body.place(p)
        XCTAssertThrowsError(try body.place(layout("庭", .jlreq), newPage: true))
        for gap: Int64 in [.min, -1, 1_073_741_824, .max] {
            XCTAssertThrowsError(try body.place(p, newPage: true, gap: gap))
        }
        let next = try XCTUnwrap(body.place(p).first)
        XCTAssertEqual(next.page, 1)
        XCTAssertEqual(next.ySP, 46_109_388)
    }

    private func expect(_ reason: P.Failure, _ operation: () throws -> P.Paragraph,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try operation(), file: file, line: line) {
            XCTAssertEqual($0 as? P.Failure, reason, file: file, line: line)
        }
    }

    func testScalarCountAndUnsupportedText() {
        for text in [" ", "漢a", "漢\n字", "か\u{3099}", "漢\u{FE00}", "𠮷"] {
            expect(.unsupportedText) { try layout(text, .jlreq) }
        }
        let gs = glyphs("漢字", .jlreq)
        for text in ["漢", "漢字語"] {
            expect(.outsideProfile) { try P.layout(text, glyphs: gs, measureSP: 655_360, profile: .jlreq) }
        }
        expect(.outsideProfile) { try layout("", .jlreq) }
    }

    func testGlyphChecksEvenForHalfWidthCells() {
        for (text, id, width): (String, UInt16, Int64) in [
            ("漢", 0, 655_360), ("、", 1, 327_680), ("「", 1, 655_359), ("漢", 1, 655_361),
            ("A", 0, 1), ("A", 1, .min), ("A", 1, 0), ("0", 2, 1_310_721), ("1", 2, .max)
        ] {
            expect(.invalidGlyph) {
                try P.layout(text, glyphs: [.init(id: id, advanceSP: width)], measureSP: 655_360, profile: .jlreq)
            }
        }
    }

    func testSegmentBudgetIncludesOptionalPunctuationWidths() throws {
        for width: Int64 in [.min, 0, 1_073_741_824, .max] {
            expect(.outsideProfile) { try layout("漢", .jlreq, width) }
        }
        expect(.outsideProfile) { try layout(String(repeating: "漢", count: 8_193), .jlreq) }
        expect(.outsideProfile) { try layout(String(repeating: "漢、", count: 3_000), .jlreq) }
        // Exactly one optional width in this text, after the comma.
        let mixed = "漢、" + String(repeating: "漢", count: 8_189)
        let fit = try layout(mixed, .jlreq, 32 * 655_360)
        XCTAssertEqual(fit.lines.last?.range.upperBound, 8_191)
        expect(.outsideProfile) { try layout(mixed + "漢", .jlreq) }
        let limit = try layout(String(repeating: "漢", count: 8_192), .jlreq, 32 * 655_360)
        XCTAssertEqual(limit.lines.count, 256)
        XCTAssertEqual(limit.lines.last?.range, 8_160..<8_192)
    }

    func testFinalFillClampsTheCumulativeMovementAfterFloatRounding() throws {
        let cases: [(Int64, Int64)] = [
            (1_000_000_000, 1_000_000_004),
            (1_000_605_987, 1_000_605_956),
            (1_000_605_988, 1_000_606_020),
            (1_000_606_019, 1_000_606_020),
            (1_000_606_020, 1_000_606_020),
            (1_000_606_021, 1_000_606_020),
            (1_000_606_053, 1_000_606_020),
            (1_073_741_823, 1_000_606_020)
        ]
        for (measure, expected) in cases {
            let line = try XCTUnwrap(layout("漢", .ltjsarticle, measure).lines.first)
            XCTAssertEqual(line.setSP, 606_020)
            XCTAssertEqual(line.advanceSP, expected)
            XCTAssertEqual(line.glyphOriginsSP, [0])
        }
    }

    func testLargestSkipDoesNotCreateBlankPages() throws {
        for profile in [P.Profile.ltjsarticle, .jlreq] {
            let p = try layout("庭の若葉が朝日に光る。", profile)
            var body = P.Body(profile)
            let first = try XCTUnwrap(body.place(p, gap: 1_073_741_823).first)
            XCTAssertEqual(first.page, 1)
            let next = try XCTUnwrap(body.place(p, gap: 1_073_741_823).first)
            XCTAssertEqual(next.page, 2)
            XCTAssertEqual(next.ySP, first.ySP)
            let count = profile == .ltjsarticle ? 40 : 37
            for _ in 1..<count { _ = try body.place(p) }
            let last = try XCTUnwrap(body.place(p, gap: 1_073_741_823).first)
            XCTAssertEqual(last.page, 3)
            XCTAssertEqual(last.ySP, first.ySP)
        }
    }
}
