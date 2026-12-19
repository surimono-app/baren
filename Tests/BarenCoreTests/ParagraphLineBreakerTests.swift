import BarenParagraph
import Foundation
import XCTest
@testable import BarenCore

final class ParagraphLineBreakerTests: XCTestCase {
    private let source = SourcePoint(file: "words.tex", line: 1, column: 1)
    private let size: Int64 = 655_360

    private func word(_ text: String, _ width: Int64, penalty: Int64 = 0) -> ParagraphWord {
        var word = ParagraphWord()
        word.width = width
        word.breakPenalty = penalty
        word.fragments = [Fragment(text: text, source: source, link: nil, size: size, width: width)]
        return word
    }

    private func breaker() -> ParagraphLineBreaker {
        var penalties = PagePenalties()
        penalties.hyphen = 12
        penalties.explicitHyphen = 34
        return ParagraphLineBreaker(storedBoxes: [1: word("X", 7), 2: word("Y", 8), 3: word("Z", 9)],
                                    penalties: penalties)
    }

    func testDiscretionaryWidthsAndChosenAlternativesAgree() throws {
        var first = word("A", 30)
        first.discretionary = DiscretionaryLists(before: 1, after: 2, replacement: 3)
        var second = word("B", 20)
        second.gapBefore = 4
        second.additionalLeading = [TeXGlue(widthSP: 5)]
        let layout = breaker()
        let segment = try XCTUnwrap(layout.segments(for: [first, second]).first)
        XCTAssertEqual(segment.widthSP, 39)
        XCTAssertEqual(segment.hyphenWidthSP, -2)
        XCTAssertEqual(segment.postBreakWidthSP, 8)
        XCTAssertEqual(segment.penalty, 12)

        var broken = [first, second]
        XCTAssertEqual(try layout.materialize(&broken, at: [1, 2], size: size, fontProfile: .bundled), [1, 2])
        XCTAssertEqual(broken.map(\.width), [37, 37])
        XCTAssertEqual(broken[0].fragments.map(\.text), ["A", "X"])
        XCTAssertEqual(broken[1].fragments.map(\.text), ["Y", "", "", "B"])
        XCTAssertEqual(broken[1].fragments.compactMap(\.flexGlue?.widthSP), [4, 5])
        var unbroken = [first, second]
        XCTAssertEqual(try layout.materialize(&unbroken, at: [2], size: size, fontProfile: .bundled), [2])
        XCTAssertEqual(unbroken.map(\.width), [39, 20])
        XCTAssertEqual(unbroken[0].fragments.map(\.text), ["A", "Z"])
        XCTAssertEqual(unbroken[1].fragments.map(\.text), ["B"])
    }

    func testMissingDiscretionaryReferenceCannotBecomeAnEmptyList() {
        let lists = [DiscretionaryLists(before: 90, after: nil, replacement: nil),
                     DiscretionaryLists(before: nil, after: 91, replacement: nil),
                     DiscretionaryLists(before: nil, after: nil, replacement: 92)]
        for (index, list) in lists.enumerated() {
            var first = word("A", 10)
            first.discretionary = list
            var words = [first, word("B", 10)]
            XCTAssertThrowsError(try breaker().segments(for: words)) {
                XCTAssertTrue(String(describing: $0).contains("Missing discretionary"))
            }
            let ends = index == 2 ? [2] : [1, 2]
            XCTAssertThrowsError(try breaker().materialize(&words, at: ends, size: size, fontProfile: .bundled)) {
                XCTAssertTrue(String(describing: $0).contains("Missing discretionary"))
            }
        }
    }

    func testMissingBoxIsDiagnosedDuringHorizontalAndJapaneseSpacingEvents() throws {
        let metrics = try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm))
        let missing = DiscretionaryLists(before: nil, after: nil, replacement: 8)
        var box = ParagraphLayout(metrics: metrics)
        try box.consume(.beginHorizontalBox(.natural, leader: false, source))
        XCTAssertThrowsError(try box.consume(.discretionary(missing, source))) {
            XCTAssertTrue(String(describing: $0).contains("Missing discretionary"))
        }
        var paragraph = ParagraphLayout(metrics: metrics)
        try paragraph.consume(.text("A", source))
        try paragraph.consume(.discretionary(missing, source))
        let font = JapaneseFontSelection(name: "upjisr-h", sizeSP: size)
        XCTAssertThrowsError(try paragraph.consume(.japaneseGlyph("日", font, source))) {
            XCTAssertTrue(String(describing: $0).contains("Missing discretionary"))
        }
    }

    func testStoredZeroWidthAndJapaneseReplacementsSurviveTheirPackingContexts() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \jfont\j=upjisr-h at 10pt\j
        \noindent\hbox{a\discretionary{}{}{\kern0pt}b}\par
        \noindent 日\discretionary{}{}{本}語\par
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                    fontProfile: .computerModern, engineProfile: .upTeX)
        let text = doc.pages.flatMap(\.runs).map(\.text).joined()
        XCTAssertTrue(text.contains("ab"), text)
        XCTAssertTrue(text.contains("日本語"), text)
    }

    func testMissingContinuationDoesNotTrapWhenInstallingPostBreakMaterial() {
        var first = word("A", 10)
        first.discretionary = DiscretionaryLists(before: nil, after: 2, replacement: nil)
        var words = [first, ParagraphWord()]
        XCTAssertThrowsError(try breaker().materialize(&words, at: [1, 2], size: size, fontProfile: .bundled)) {
            XCTAssertTrue(String(describing: $0).contains("Missing continuation"))
        }
    }

    func testEmptyPostListDiffersFromZeroWidthMaterial() throws {
        let zero = word("", 0)
        let layout = ParagraphLineBreaker(storedBoxes: [1: zero], penalties: PagePenalties())
        var first = word("A", 3)
        first.discretionary = .empty
        XCTAssertNil(try layout.segments(for: [first])[0].postBreakWidthSP)
        XCTAssertEqual(try breaker().segments(for: [first])[0].penalty, 34)
        first.discretionary = DiscretionaryLists(before: nil, after: 1, replacement: nil)
        XCTAssertEqual(try layout.segments(for: [first])[0].postBreakWidthSP, 0)
    }

    func testIncludedHyphenStillForbidsAPageBreakWithFullBrokenPenalty() throws {
        var first = word("av", 655362)
        first.hyphenAtBreak = word("-", 218453).fragments.first
        first.isAutomaticHyphen = true
        var parts = [first, word("ailable", 0)]
        let ends = try breaker().materialize(&parts, at: [1, 2], size: size, fontProfile: .computerModern,
                                             includeHyphens: true)
        XCTAssertEqual(ends, [1, 2])
        XCTAssertNil(parts[0].hyphenAtBreak)
        XCTAssertEqual(parts[0].fragments.last?.text, "av-")
        var penalties = PagePenalties()
        penalties.broken = 10_000
        let candidate = InterlineBreak(after: parts[0], first: false, beforeLast: false, beforeDisplay: false,
                                       penalties: penalties, compactHeading: false, canBreakAtGlue: true)
        XCTAssertEqual(candidate?.penalty, 10_000)
    }

    func testUnusedAutomaticHyphensJoinOnlyWithinALineAndKeepTheFinalPenalty() throws {
        var a = word("a", 10), b = word("b", 11, penalty: -400)
        a.isAutomaticHyphen = true
        b.endsWithExplicitPenalty = true
        var joined = [a, b, a, b]
        let layout = breaker()
        let ends = try layout.materialize(&joined, at: [2, 3, 4], size: size, fontProfile: .bundled)
        XCTAssertEqual(ends, [1, 2, 3])
        XCTAssertEqual(joined.map { $0.fragments.map(\.text).joined() }, ["ab", "a", "b"])
        XCTAssertEqual(joined[0].width, 21)
        XCTAssertTrue(joined[0].endsWithExplicitPenalty)
        XCTAssertEqual(joined[0].breakPenalty, -400)
        XCTAssertTrue(joined[1].isAutomaticHyphen)
    }

    func testRejoinedComputerModernWordRecomputesKerningAndSourceOffsets() throws {
        var first = word("A", 1), second = word("Vx", 1)
        let other = SourcePoint(file: "letters.tex", line: 2, column: 4)
        first.isAutomaticHyphen = true
        second.prefixWidth = 1
        second.fragments[0].source = other
        second.fragments[0].origins = [(offset: 1, point: source)]
        var words = [first, second]
        let ends = try breaker().materialize(&words, at: [2], size: size, fontProfile: .computerModern)
        XCTAssertEqual(ends, [1])
        let merged = try XCTUnwrap(words.first)
        let fragment = try XCTUnwrap(merged.fragments.first)
        XCTAssertEqual(fragment.text, "AVx")
        XCTAssertEqual(fragment.origins.map(\.offset), [1, 2])
        XCTAssertEqual(fragment.origins.map(\.point), [other, source])
        let width = try StockTextFace.select(.regular, at: size).shape("AVx", at: size).width
        XCTAssertEqual(merged.width, width)
        XCTAssertEqual(fragment.width, width)
    }

    func testHyphenPenaltyReplacesTheWordPenaltyAndAdjustedWidthOnlyAffectsTeXScoring() throws {
        var first = word("A", 30, penalty: 10_000)
        first.hyphenAtBreak = word("-", 10).fragments.first
        first.hyphenAdjustment = 4
        first.prefixWidth = 34
        // Both the first and the second break fit before adding the hyphen.
        let words = [first, word("B", 5, penalty: 30), word("C", 12)]
        let layout = breaker()
        let segment = try XCTUnwrap(layout.segments(for: words).first)
        XCTAssertEqual(segment.widthSP, 34)
        XCTAssertEqual(segment.penalty, 12)
        XCTAssertEqual(segment.hyphenWidthSP, 4)
        XCTAssertEqual(try layout.raggedBreaks(for: words, measure: 40), [1, 3])
        XCTAssertEqual(try layout.raggedBreaks(for: words, measure: 39), [2, 3])
    }

    func testRaggedBreakerPreservesForcedAndForbiddenBreaksAndBoundsItsScan() throws {
        let layout = breaker()
        let forced = word("A", 50, penalty: -10_000), forbidden = word("B", 50, penalty: 10_000)
        XCTAssertEqual(try layout.raggedBreaks(for: [], measure: 100), [])
        XCTAssertEqual(try layout.raggedBreaks(for: [forced, forbidden], measure: 100), [1, 2])
        XCTAssertEqual(try layout.raggedBreaks(for: [forbidden, forced], measure: 60), [2])
        let limit = Array(repeating: forbidden, count: 512)
        XCTAssertEqual(try layout.raggedBreaks(for: limit, measure: 100), [512])
        XCTAssertThrowsError(try layout.raggedBreaks(for: limit + [forbidden], measure: 100)) {
            XCTAssertTrue(String(describing: $0).contains("512 words"))
        }
    }
}
