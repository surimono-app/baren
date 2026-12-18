import XCTest
@testable import BarenCore

final class ColumnContinuationTests: XCTestCase {
    private func makeContinuation(cut: Int, count: Int, depthOverride: Int64? = 11,
                                  notes: [ColumnFootnote] = []) throws -> ColumnContinuation {
        let boxes = (0..<count).map { index in
            PageBox(start: PageCut(boxes: index), baseline: Int64(index + 1) * 30,
                    height: 8, depth: 1, cumulativeFlex: PageFlex(), widthContribution: 9)
        }
        var page = BarenPage(widthSP: 50, heightSP: 200)
        var marks: [ColumnMark]?
        var writes: [Int]?
        let remainder = try ColumnRemainder(splitting: &page, marks: &marks, writes: &writes,
            after: PageCut(boxes: cut), boxes: boxes, history: PageBreakHistory(), nativeLines: [], nativeNodes: [])
        let position = ColumnBodyPosition(y: 65, previousLine: (60, 1, 7))
        return ColumnContinuation(remainder, notes: notes, position: position, depthOverride: depthOverride, left: 9, top: 22)
    }

    func testAMovedClassCanPrecedeTheNextBox() throws {
        func note(_ register: Int) -> ColumnFootnote {
            var item = ColumnFootnote(page: BarenPage(widthSP: 80, heightSP: 200), height: 6, depth: 1,
                                      skip: TeXGlue(), limit: 40, writes: [],
                                      source: SourcePoint(file: "held.tex", line: 2, column: 5))
            let line = StoredHorizontalBox(id: 3, material: -3, writes: [], width: 8, height: 6, depth: 1)
            let box = StoredHorizontalBox(id: 1, material: -1, writes: [], verticalList: [.box(line)],
                                          width: 8, height: 6, depth: 1)
            item.canTransfer = true
            item.insertion = NativeFootnoteInsertion(register: register, box: box, operations: [:])
            item.reservation = .measured(afterBox: 2)
            return item
        }
        let moved = try makeContinuation(cut: 1, count: 2, notes: [note(254)])
        XCTAssertEqual(try moved.movedFootnoteRegister(standardOutput: true), 254)
        XCTAssertThrowsError(try moved.movedFootnoteRegister(standardOutput: false))
        let mixed = try makeContinuation(cut: 1, count: 2, notes: [note(254), note(253)])
        XCTAssertThrowsError(try mixed.movedFootnoteRegister(standardOutput: true)) { error in
            XCTAssertTrue(error is EngineDiagnostic)
        }
        let noLine = try makeContinuation(cut: 2, count: 2, notes: [note(254)])
        XCTAssertNil(try noLine.movedFootnoteRegister(standardOutput: true))
        let pair = try makeContinuation(cut: 2, count: 2, notes: [note(254), note(254)])
        XCTAssertEqual(try pair.movedFootnoteRegister(standardOutput: true), 254)
        var split = note(254)
        split.reservation = .end(afterBox: 2)
        let end = try makeContinuation(cut: 2, count: 2, notes: [split])
        XCTAssertEqual(try end.movedFootnoteRegister(standardOutput: true), 254)
    }

    func testCutBeforeFirstBoxPreservesLeadingSpaceEvenWhenTheTopChanges() throws {
        let continuation = try makeContinuation(cut: 0, count: 2)
        let placement = try continuation.placement(left: 5, top: 17, originY: 4,
            firstBaseline: { _ in XCTFail("Unexpected first baseline"); return 0 },
            topFlex: unexpectedTopFlex())
        XCTAssertEqual(placement.dx, -4)
        XCTAssertEqual(placement.dy, -5)
        XCTAssertEqual(placement.originY, 4)
        XCTAssertEqual(continuation.previousDepth, 11)
    }

    func testCutAfterBoxUsesOnlyTheFirstRemainingHeight() throws {
        let continuation = try makeContinuation(cut: 1, count: 2, depthOverride: nil)
        XCTAssertEqual(continuation.previousDepth, 1)
        var heights: [Int64] = []
        let placement = continuation.placement(left: 31, top: 17, originY: 4, firstBaseline: { height in
            heights.append(height)
            return 19
        }, topFlex: PageFlex())
        XCTAssertEqual(heights, [8])
        XCTAssertEqual(placement.dx, 22)
        XCTAssertEqual(placement.dy, -41)
        let moved = continuation.position.translated(by: placement.dy)
        XCTAssertEqual(moved.y, 24)
        XCTAssertEqual(moved.previousLine?.baseline, 19)
        XCTAssertEqual(moved.previousLine?.paragraphSkip, 7)
        XCTAssertThrowsError(try continuation.placement(left: 31, top: 17, originY: 4,
            firstBaseline: { _ in 19 }, topFlex: unexpectedTopFlex()))
    }

    func testNoRemainingBoxesKeepsDepthWithoutReadingTopskip() throws {
        let continuation = try makeContinuation(cut: 2, count: 2)
        let placement = try continuation.placement(left: 11, top: 101, originY: 91,
            firstBaseline: { _ in XCTFail("Unexpected first baseline"); return 0 },
            topFlex: unexpectedTopFlex())
        XCTAssertEqual(placement.dy, 0)
        XCTAssertEqual(continuation.previousDepth, 11)
    }

    private func unexpectedTopFlex() throws -> PageFlex {
        throw BarenError("Reading new topskip")
    }
}
