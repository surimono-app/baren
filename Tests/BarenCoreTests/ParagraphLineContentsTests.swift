import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLineContentsTests: XCTestCase {
    private let source = SourcePoint(file: "line.tex", line: 1, column: 3)
    private let size = 10 * scaledPointsPerPoint

    private func word(_ text: String, width: Int64) -> ParagraphWord {
        var result = ParagraphWord()
        result.fragments = [Fragment(text: text, source: source, link: nil, size: size, width: width)]
        result.width = width
        return result
    }

    func testOnlyALaterLineDropsDiscardableSegmentsAndKeepsTheOriginalIndices() {
        var discard = word("", width: 7)
        discard.emptyDiscardableSegment = true
        var b = word("B", width: 24)
        b.gapBefore = 10
        let paragraph = [discard, b, discard, discard, b]
        let first = ParagraphLineContents(paragraph, in: 0..<2)
        let second = ParagraphLineContents(paragraph, in: 2..<5)
        XCTAssertEqual(first.words.indices, 0..<2)
        XCTAssertEqual(first.naturalWidth, 41)
        XCTAssertFalse(first.isFinal)
        XCTAssertEqual(second.words.indices, 4..<5)
        XCTAssertEqual(second.naturalWidth, 24)
        XCTAssertTrue(second.isFinal)
        XCTAssertThrowsError(try first.finalPackingBadness(width: 41, settings: LineBreakSettings()))
        let empty = ParagraphLineContents(paragraph, in: 2..<4)
        XCTAssertEqual(empty.words.startIndex, 4)
        XCTAssertNil(empty.unadjustedNodes(settings: LineBreakSettings(), size: size, fallbackSource: source))
    }

    func testRetainedGlueAndFinalPackingUseTheSameLineStart() throws {
        var a = word("A", width: 11)
        a.gapBefore = 100
        a.additionalLeading = [TeXGlue(widthSP: 9, stretch: .init(amountSP: 1, order: 1))]
        let inner = TeXGlue(stretch: .init(amountSP: 7))
        a.fragments.append(Fragment(flexGlue: inner, text: "", source: source, link: nil, size: size, width: 0))
        var b = word("B", width: 13)
        b.gapBefore = 5
        b.gapStretch = 4
        b.additionalLeading = [TeXGlue(widthSP: 7, stretch: .init(amountSP: 9))]
        var settings = LineBreakSettings()
        settings.left = TeXGlue(widthSP: 3)
        settings.right = TeXGlue(widthSP: 2)
        settings.lastLineFill = TeXGlue(widthSP: 5)
        let line = ParagraphLineContents([word("X", width: 20), a, b], in: 1..<3)
        XCTAssertEqual(line.naturalWidth, 36)
        let raw = try XCTUnwrap(line.unadjustedNodes(settings: settings, size: size, fallbackSource: nil))
        XCTAssertEqual(raw.width, 46)
        XCTAssertEqual(raw.fragments.compactMap(\.flexGlue),
                       [settings.left, inner, b.leadingGlue, b.additionalLeading[0], settings.lastLineFill, settings.right])
        // Shortfall and normal stretch are both 20 sp. The first word's
        // discarded infinite stretch must not make this a perfect fit.
        XCTAssertEqual(try line.finalPackingBadness(width: 66, settings: settings), 100)
        XCTAssertEqual(try line.finalPackingBadness(width: 45, settings: settings), 1_000_000)
        XCTAssertEqual(try line.finalPackingBadness(width: 46, settings: settings), 0)
    }

    func testPackedSpanAndLeaderOffsetsFollowOnlyRetainedFragments() throws {
        let a = word("A", width: 11)
        var discard = word("", width: 1)
        discard.emptyDiscardableSegment = true
        var b = word("B", width: 13)
        b.gapBefore = 2
        b.packedSpans[0] = .init(count: 1, height: 7, depth: 4, raw: nil, material: 42,
                                 boxHeight: nil, boxDepth: nil, shift: 0, runningRules: [:])
        // Neither the skipped leading segment nor this empty marker should
        // count toward the position of the real leader in the unpacked list.
        b.fragments.append(Fragment(text: "", source: source, link: nil, size: size, width: 0))
        var leader = Fragment(text: "", source: source, link: nil, size: size, width: 0)
        leader.leader = HorizontalLeader(alignment: .aligned, width: 11, height: 5, depth: 1, fragments: a.fragments)
        b.leaderPrefixExtents[2] = (height: 7, depth: 4)
        b.fragments.append(leader)
        var settings = LineBreakSettings()
        settings.left = TeXGlue(widthSP: 3)
        let line = ParagraphLineContents([a, discard, a, b], in: 1..<4)
        let raw = try XCTUnwrap(line.unadjustedNodes(settings: settings, size: size, fallbackSource: nil))
        XCTAssertEqual(raw.fragments.map(\.text), ["", "A", "", "B", "", "", "", ""])
        XCTAssertEqual(raw.packedSpans[3]?.material, 42)
        XCTAssertEqual(raw.fragments[4].leader?.width, 11)
        XCTAssertEqual(raw.leaderPrefixExtents[4]?.height, 7)
        XCTAssertEqual(raw.leaderPrefixExtents[4]?.depth, 4)
        XCTAssertEqual(raw.width, 29)
    }

    func testFinalLineAddsItsOwnPenaltyAndFillBeforeTheRightSkip() throws {
        var a = word("A", width: 11)
        a.endsWithExplicitPenalty = true
        a.breakPenalty = 77
        let settings = LineBreakSettings()
        let first = ParagraphLineContents([a, a], in: 0..<1)
        let last = ParagraphLineContents([a, a], in: 1..<2)
        let left = try XCTUnwrap(first.unadjustedNodes(settings: settings, size: size, fallbackSource: nil))
        let right = try XCTUnwrap(last.unadjustedNodes(settings: settings, size: size, fallbackSource: nil))
        XCTAssertEqual(left.fragments.compactMap(\.horizontalPenalty), [77])
        XCTAssertEqual(left.fragments.compactMap(\.flexGlue), [settings.right])
        XCTAssertEqual(right.fragments.compactMap(\.horizontalPenalty), [77, 10_000])
        XCTAssertEqual(right.fragments.compactMap(\.flexGlue), [settings.lastLineFill, settings.right])
    }
}
