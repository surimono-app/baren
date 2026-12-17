import XCTest
@testable import BarenCore

final class DVIBoxCursorTests: XCTestCase {
    private func word(_ count: Int) -> ParagraphWord {
        let point = SourcePoint(file: "nested.tex", line: 2, column: 3)
        var word = ParagraphWord()
        word.fragments = Array(repeating: Fragment(text: "A", source: point, link: nil,
                                                   size: 655_360, width: 3), count: count)
        return word
    }

    private func span(_ n: Int, raw: ParagraphWord? = nil, replacement: Bool = false) -> ParagraphWord.PackedSpan {
        .init(count: n, height: 7, depth: 2, raw: raw, material: nil, boxHeight: nil, boxDepth: nil,
              shift: 0, runningRules: [:], isDiscretionaryReplacement: replacement)
    }

    func testSiblingsUseRelativeOffsetsAndReturnToTheirOwnParent() throws {
        var outer = word(6)
        var inner = word(4)
        inner.packedSpans = [0: span(2), 2: span(1), 3: span(1, replacement: true)]
        outer.packedSpans[1] = span(4, raw: inner)
        var cursor = DVIBoxCursor()
        XCTAssertNil(try cursor.box(at: 0, in: outer))
        let first = try XCTUnwrap(cursor.box(at: 1, in: outer))
        let parent = try XCTUnwrap(first.parent)
        XCTAssertNil(parent.parent)
        XCTAssertTrue(try cursor.box(at: 2, in: outer) === first)
        let second = try XCTUnwrap(cursor.box(at: 3, in: outer))
        XCTAssertFalse(first === second)
        XCTAssertTrue(second.parent === parent)
        XCTAssertTrue(try cursor.box(at: 4, in: outer) === parent)
        XCTAssertNil(try cursor.box(at: 5, in: outer))
    }

    func testAChildMayNotCrossItsParentEvenWhenItFitsInTheWord() {
        var outer = word(4)
        var inner = word(2)
        inner.packedSpans[0] = span(3)
        outer.packedSpans[0] = span(2, raw: inner)
        var cursor = DVIBoxCursor()
        XCTAssertThrowsError(try cursor.box(at: 0, in: outer))
    }
}
