import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLineCaptureTests: XCTestCase {
    private let point = SourcePoint(file: "line.tex", line: 5, column: 3)
    private let size: Int64 = 655_360

    private func fragment(_ text: String, width: Int64 = 0, mark: LayoutMark? = nil) -> Fragment {
        Fragment(mark: mark, text: text, source: point, link: nil, size: size, width: width)
    }

    func testNativeCoordinatesBecomeLocalIncludingNegativeKerns() {
        var native = ParagraphLineCapture(.native(origin: 107))
        var packed = ParagraphLineCapture(.packed)
        var first = fragment("A", width: 9)
        first.flexGlue = TeXGlue(widthSP: 9)
        for (x, f) in [(3, first), (10, fragment("B", width: 7)),
                       (17, fragment("-", width: 2))] {
            packed.append(f, at: Int64(x), gapSize: size)
            native.append(f, at: 107 + Int64(x), gapSize: size)
        }
        for line in [native, packed] {
            XCTAssertEqual(line.word.fragments.map(\.text), ["", "A", "", "B", "-"])
            XCTAssertEqual(line.word.fragments.map(\.width), [3, 9, -2, 7, 2])
            XCTAssertTrue(line.word.fragments.allSatisfy { $0.flexGlue == nil })
            XCTAssertEqual(line.word.fragments.filter { $0.text.isEmpty }.map(\.size), [size, size])
            XCTAssertEqual(line.word.width, 19)
        }
    }

    func testOnlyInnerBoxesKeepAdjustmentsAndMigratingMarks() {
        var packed = ParagraphLineCapture(.packed)
        var native = ParagraphLineCapture(.native(origin: -10))
        let mark = ColumnMark.tex(TeXPageMark(number: 1, tokens: []))
        let note = ColumnFootnote(page: BarenPage(widthSP: 100, heightSP: 200), height: 4, depth: 2,
                                  skip: TeXGlue(), limit: 100, writes: [], source: point)
        for m: LayoutMark in [.pageMark(mark), .footnote(note), .write(12), .anchor("a"), .savePosition(19)] {
            let item = fragment("", mark: m)
            packed.append(item, at: 0, gapSize: size)
            native.append(item, at: -10, gapSize: size)
        }
        XCTAssertTrue(packed.retainAdjustment(7))
        XCTAssertFalse(native.retainAdjustment(7))
        XCTAssertEqual(packed.word.verticalAdjustments, [7])
        XCTAssertTrue(native.word.verticalAdjustments.isEmpty)
        XCTAssertEqual(packed.word.fragments.count, 5)
        XCTAssertEqual(native.word.fragments.count, 3)
        guard native.word.fragments.count == 3, case .anchor("a")? = native.word.fragments[1].mark else {
            return XCTFail("A destination stays between the two deferred operations")
        }
        for capture in [native, packed] {
            XCTAssertEqual(capture.word.fragments.flatMap(\.deferredOperationIDs), [12, 19])
        }
    }
}
