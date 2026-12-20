import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphBreakingTests: XCTestCase {
    private func paragraph(_ settings: String, _ body: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}"# + settings + #"\noindent "# + body + #"\par\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source])
    }

    func testShapedParagraphKeepsCompetingLineCountsAcrossAForcedBreak() throws {
        let gap = TeXGlue(widthSP: 1, stretch: .init(amountSP: 9), shrink: .init(amountSP: 2))
        var settings = LineBreakSettings()
        settings.pretolerance = 0
        settings.tolerance = 600
        settings.emergencyStretchSP = 14
        settings.shape = [
            LineMeasure(indentSP: 3, widthSP: 27),
            LineMeasure(indentSP: -2, widthSP: 21),
            LineMeasure(indentSP: 0, widthSP: 29)
        ]
        let words: [Int64] = [10, 9, 6, 7, 6, 9, 9, 7, 8, 10, 7, 8, 7, 7, 9, 6, 8, 8]
        let items = words.enumerated().map { i, width in
            LineSegment(widthSP: width, leading: gap, penalty: i == 7 ? -10_000 : 0)
        }

        // The first pass can reach only word 3. On the next pass the
        // forced break at 8 has competing prefixes of different lengths.
        let cases: [(Int64, [Int], Int64, Int)] = [
            (0, [2, 5, 8, 11, 14, 17, 18], 3_914, 36),
            (1, [2, 4, 6, 8, 11, 14, 17, 18], 174_693, 65),
            (-1, [2, 5, 8, 11, 15, 18], 8_138, 65)
        ]
        for (looseness, ends, demerits, candidates) in cases {
            settings.looseness = looseness
            var trace: [LineBreakCandidate] = []
            let result = try TeXLineBreaker.breakLines(items, measureSP: 29, settings: settings) { trace.append($0) }
            XCTAssertEqual(result.pass, .hyphenated)
            XCTAssertEqual(result.lines.map(\.end), ends)
            XCTAssertEqual(result.lines.last?.totalDemerits, demerits)
            XCTAssertEqual(trace.count, candidates)
            XCTAssertEqual(trace.filter { $0.pass == .first }.map(\.end), [3])
            XCTAssertFalse(trace.contains(where: \.artificial))
            XCTAssertFalse(trace.contains { $0.start < 8 && $0.end > 8 })
        }
    }

    func testDiscardableTailCancelsFillUntilTheParagraphEnd() throws {
        let end = LineSegment(widthSP: 0, discardableAtLineStart: true)
        let ordinary = LineSegment(widthSP: 30, penalty: -10_000)
        let penalty = LineSegment(widthSP: 0, penalty: 75, discardableAtLineStart: true)
        var settings = LineBreakSettings()
        let first = try TeXLineBreaker.breakLines([ordinary, penalty, end], measureSP: 100, settings: settings)
        XCTAssertEqual(first.lines.map(\.end), [1, 2, 3])
        XCTAssertEqual(first.lines.map(\.badness), [10_000, 0, 10_000])

        // The next penalty sees the right skip minus the future fill.
        // A nonempty post-list protects that fill instead.
        settings.right = settings.lastLineFill
        let ragged = try TeXLineBreaker.breakLines([ordinary, penalty, end], measureSP: 100, settings: settings)
        XCTAssertEqual(ragged.lines.map(\.end), [1, 3])
        XCTAssertEqual(ragged.lines.map(\.badness), [0, 0])
        let post = LineSegment(widthSP: 30, penalty: -10_000, postBreakWidthSP: 0)
        let protected = try TeXLineBreaker.breakLines([post, end], measureSP: 100)
        XCTAssertEqual(protected.lines.map(\.end), [1, 2])
        XCTAssertEqual(protected.lines.last?.badness, 0)
    }

    func testLargeFinitePrefixPreservesHigherOrderLeadingAndFinalGlue() throws {
        var large = LineElasticity()
        for _ in 0..<8192 { large.add(.init(stretch: .init(amountSP: 1_073_741_823))) }
        let fil = TeXGlue(stretch: .init(amountSP: 65_536, order: 1))
        let fixed = LineSegment(widthSP: 1, internalGlue: large)
        for final in [false, true] {
            var settings = LineBreakSettings()
            settings.lastLineFill = final ? fil : .init()
            let tail = LineSegment(widthSP: 1, leading: final ? .init() : fil)
            let output = try TeXLineBreaker.breakLines([fixed, fixed, tail], measureSP: 100, settings: settings)
            XCTAssertEqual(output.lines.map(\.adjustment.order), [1])
        }
    }

    func testOverlappingPatternsUseTheLargestWeightIncludingAnEvenWeight() throws {
        let patterns = try TeXHyphenator(patterns: ["a1b", "ba2b", ".b3a"])
        XCTAssertEqual(patterns.positions(in: "babab", leftMinimum: 1, rightMinimum: 1), [1])
        XCTAssertEqual(patterns.positions(in: "Babab", leftMinimum: 1, rightMinimum: 1, uppercaseInitial: false), [])
        XCTAssertThrowsError(try TeXHyphenator(patterns: ["ab", "ab"]))
        XCTAssertThrowsError(try TeXHyphenator(patterns: ["a12b"]))
    }

    func testPlainEnglishExceptionsAndBoundaryMinima() {
        let english = TeXHyphenator.americanEnglish
        XCTAssertGreaterThan(english.patternCount, 4000)
        XCTAssertEqual(english.positions(in: "internationalization"), [2,5,7,11,13,16])
        XCTAssertEqual(english.positions(in: "reproducibility"), [2,5,12])
        XCTAssertEqual(english.positions(in: "obligatory"), [5,6])
        XCTAssertEqual(english.positions(in: "project"), [])
        XCTAssertEqual(english.positions(in: "Internationalization", leftMinimum: 6, rightMinimum: 6), [7,11,13])
        XCTAssertEqual(english.positions(in: String(repeating:"a",count:64)), [])
    }

    func testEmergencyPassUsesExtraStretchForScoringOnly() throws {
        let words = [LineSegment(widthSP: 14), LineSegment(widthSP: 14, leading: .init(widthSP: 1)),
                     LineSegment(widthSP: 14, leading: .init(widthSP: 1)), LineSegment(widthSP: 14, leading: .init(widthSP: 1))]
        var settings = LineBreakSettings()
        settings.pretolerance = 0
        settings.tolerance = 10
        settings.emergencyStretchSP = 10
        let result = try TeXLineBreaker.breakLines(words, measureSP: 32, settings: settings)
        XCTAssertEqual(result.pass, .emergency)
        XCTAssertEqual(result.lines.map(\.end), [2,4])
        var first = result.lines[0].adjustment
        XCTAssertEqual(try first.width(of: .init(widthSP: 1)), 1)
    }

    func testFirstPassCanCompleteWithoutAutomaticDiscretionaries() throws {
        let plain = try TeXLineBreaker.firstPass([.init(widthSP: 30)], measureSP: 50)
        XCTAssertEqual(plain?.pass, .first)
        XCTAssertNil(try TeXLineBreaker.firstPass([.init(widthSP: 60)], measureSP: 50))
    }

    func testNegativeTotalFiniteShrinkUsesFullShrinkButZeroTotalStaysNatural() throws {
        let positive = TeXGlue(widthSP: 100, shrink: .init(amountSP: 5))
        let negative = TeXGlue(widthSP: 200, shrink: .init(amountSP: -7))
        var elasticity = LineElasticity()
        elasticity.add(positive)
        elasticity.add(negative)
        var setting = LineGlueAdjustment(shortfallSP: -1, elasticity: elasticity)
        XCTAssertEqual(try setting.width(of: positive), 95)
        XCTAssertEqual(try setting.width(of: negative), 207)

        elasticity.add(TeXGlue(shrink: .init(amountSP: 2)))
        var cancelled = LineGlueAdjustment(shortfallSP: -1, elasticity: elasticity)
        XCTAssertEqual(try cancelled.width(of: positive), 100)
        XCTAssertEqual(try cancelled.width(of: negative), 200)
    }

    func testInvalidInputReturnsAnErrorWithoutIntegerOverflow() {
        XCTAssertThrowsError(try TeXLineBreaker.breakLines([.init(widthSP: .max)], measureSP: 30))
        XCTAssertThrowsError(try TeXLineBreaker.breakLines([.init(widthSP: 10, penalty: .min)], measureSP: 30))
        var settings = LineBreakSettings()
        settings.hangAfter = .min
        XCTAssertThrowsError(try TeXLineBreaker.breakLines([.init(widthSP: 10)], measureSP: 30, settings: settings))
        var glue = LineElasticity()
        glue.add(.init(stretch: .init(amountSP: .max)))
        XCTAssertThrowsError(try TeXLineBreaker.breakLines([.init(widthSP: 10, internalGlue: glue)], measureSP: 30))
    }

    func testHalfUnitRoundingOfAccumulatedPositiveAndNegativeGlue() throws {
        let g = TeXGlue(widthSP: 500, stretch: .init(amountSP: 109226), shrink: .init(amountSP: 72817))
        var s = LineElasticity()
        for _ in 0..<4 { s.add(g) }
        var positive = LineGlueAdjustment(shortfallSP: 1, elasticity: s)
        XCTAssertEqual(try (0..<4).map { _ in try positive.width(of: g) }, [500,501,500,500])
        XCTAssertThrowsError(try positive.width(of: .init(widthSP: .max)))
        var negative = LineGlueAdjustment(shortfallSP: -1, elasticity: s)
        XCTAssertEqual(try (0..<4).map { _ in try negative.width(of: g) }, [500,499,500,500])
    }

    func testWordFragmentsStaySearchableWhenTheBreakIsUnused() throws {
        let doc = try paragraph(#"\rightskip=0pt plus 1fil\pretolerance=-1\hsize=220pt "#,
                                "an internationalization and typography")
        let runs=doc.pages.flatMap(\.runs)
        XCTAssertTrue(runs.contains { $0.text == "internationalization" && $0.glyphOffsetsSP?.count == 20 })
        XCTAssertTrue(runs.contains { $0.text == "typography" })
    }

    func testShapeRegistersAndLocalResetAgainstReference() throws {
        let code = #"\parshape=2 4pt 50pt -3pt 65pt {\parshape=1 7pt 23pt\typeout{\the\parshapedimen3}}\typeout{\the\parshape/\the\parshapeindent8/\the\parshapelength2}\hangindent=-7pt\looseness=2\par\typeout{\the\parshape/\the\hangindent/\the\looseness}"#
        XCTAssertEqual(try TeXEngine.evaluate(entry:"main.tex",files:["main.tex":code]).messages,
                       ["7.0pt","2/-3.0pt/65.0pt","0/0.0pt/0"])
    }

    func testUnreachableShapeCountFailsAtTheSource() {
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": #"\parshape=8193 "#])) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point.file,"main.tex")
        }
    }
}
