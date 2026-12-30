import Foundation
import XCTest
@testable import BarenCore

final class BibliographyOrderTests: XCTestCase {
    private typealias Order = BibliographyOrder

    func testCompleteLevelsBeforeAnotherField() throws {
        let fields = [["á", "A"], ["a", "Z"], ["a", "A"], ["A", "Z"], ["A", "A"]]
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .english), [4, 3, 2, 1, 0])
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .german, caseOrder: .lowerFirst),
                       [2, 1, 4, 3, 0])
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .french, caseOrder: .ignoreCase),
                       [2, 4, 1, 3, 0])
        // Primary differences later in the field outrank earlier accents.
        XCTAssertEqual(try Order.sortedIndices(of: [["az"], ["áb"], ["âa"]], language: .english), [2, 1, 0])
    }

    func testFieldBoundariesAndEqualKeysKeepAllIndices() throws {
        let fields = [["ab", "c"], ["a", "bc"], ["ab", ""], ["a", "bc"], ["", "abc"]]
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .english), [4, 1, 3, 2, 0])
        let tied = [["é"], ["e\u{301}"], ["é\u{0}"], ["É"], ["é"], ["e"]]
        XCTAssertEqual(try Order.sortedIndices(of: tied, language: .french), [5, 3, 0, 1, 2, 4])
        XCTAssertEqual(try Order.sortedIndices(of: tied, language: .french, caseOrder: .ignoreCase),
                       [5, 0, 1, 2, 3, 4])
        XCTAssertEqual(try Order.sortedIndices(of: [[""], ["\0"], [""]], language: .english), [0, 1, 2])
    }

    func testLocaleIsLocalToTheInvocation() throws {
        let fields = [["Ö"], ["O"], ["Å"], ["Z"], ["Ä"]]
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .swedish), [1, 3, 2, 4, 0])
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .english), [2, 4, 1, 0, 3])
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .swedish), [1, 3, 2, 4, 0])
        XCTAssertEqual(try Order.sortedIndices(of: [["ñandú"], ["nube"], ["Oro"]], language: .spanish), [1, 0, 2])
        XCTAssertNil(Order.Language(rawValue: "xx"))
    }

    func testJapaneseFourthLevelAndExplicitReading() throws {
        let kana = [["カ", "a"], ["か", "z"], ["ｶ", "a"]]
        XCTAssertEqual(try Order.sortedIndices(of: kana, language: .japanese), [1, 0, 2])
        XCTAssertEqual(try Order.sortedIndices(of: kana, language: .japanese, caseOrder: .ignoreCase), [0, 2, 1])
        let fields = [["やまだ", "山田"], ["あべ", "阿部"], ["あおき", "青木"]]
        XCTAssertEqual(try Order.sortedIndices(of: fields, language: .japanese), [2, 1, 0])
    }

    func testDimensions() throws {
        XCTAssertEqual(try Order.sortedIndices(of: [], language: .english), [])
        XCTAssertEqual(try Order.sortedIndices(of: [Array(repeating: "", count: 16)], language: .english), [0])
        XCTAssertThrowsError(try Order.sortedIndices(of: [[]], language: .english))
        XCTAssertThrowsError(try Order.sortedIndices(of: [Array(repeating: "", count: 17)], language: .english))
        XCTAssertThrowsError(try Order.sortedIndices(of: [["a"], ["b", "c"]], language: .english)) { error in
            XCTAssertTrue(String(describing: error).contains("row 2"))
        }
        let oversized = String(repeating: "a", count: 16_385)
        XCTAssertThrowsError(try Order.sortedIndices(of: [[oversized], ["b", "c"]], language: .english)) { error in
            XCTAssertTrue(String(describing: error).contains("row 2"))
        }
        let full = Array(repeating: [""], count: 8192)
        XCTAssertEqual(try Order.sortedIndices(of: full, language: .english), Array(full.indices))
        XCTAssertThrowsError(try Order.sortedIndices(of: full + [["a"]], language: .english))
    }

    func testTotalBytesIncludeMultibyteFields() throws {
        let full = Array(repeating: [String(repeating: "\u{1F600}", count: 16_384)], count: 16)
        XCTAssertEqual(try Order.sortedIndices(of: full, language: .english), Array(full.indices))
        XCTAssertThrowsError(try Order.sortedIndices(of: full + [["x"]], language: .english)) { error in
            XCTAssertTrue(String(describing: error).contains("1 MiB of UTF-8 at row 17, field 1"))
        }
    }

    func testExpansionAndIgnorablesAllCountTowardsElementLimit() throws {
        let field = String(repeating: "\u{FDFA}", count: 3640) + String(repeating: "\0", count: 16)
        let full = Array(repeating: [field], count: 16)
        XCTAssertEqual(try Order.sortedIndices(of: full, language: .english), Array(full.indices))
        XCTAssertThrowsError(try Order.sortedIndices(of: full + [["x"]], language: .english)) { error in
            XCTAssertTrue(String(describing: error).contains("1048576 elements at row 17, field 1"))
        }
        for value in [field + "\0", String(repeating: "Å", count: 8193)] {
            XCTAssertThrowsError(try Order.sortedIndices(of: [["ok", value]], language: .english)) { error in
                XCTAssertTrue(String(describing: error).contains("row 1, field 2"))
            }
        }
    }

    func testInterruptionDuringPreparationAndComparison() throws {
        let rows = [["é", "b"], ["あ", "a"], ["é", "a"]]
        var total = 0
        let order = try Order.order(rows, language: .japanese, caseOrder: .upperFirst) { total += 1 }
        XCTAssertEqual(order, [2, 0, 1])
        XCTAssertGreaterThan(total, rows.count * 2)
        for stop in 1...total {
            var visited = 0
            XCTAssertThrowsError(try Order.order(rows, language: .japanese, caseOrder: .upperFirst) {
                visited += 1
                if visited == stop { throw CancellationError() }
            }) { error in
                XCTAssertTrue(error is CancellationError)
            }
            XCTAssertEqual(visited, stop)
        }
    }

    func testLongEqualKeysPollInsideTheComparator() throws {
        func comparisonCost(_ n: Int) throws -> Int {
            let text = String(repeating: "a", count: n)
            var preparation = 0, total = 0
            _ = try BibliographyKey(text, upperFirst: true) { preparation += 1 }
            let rows = [[text], [text]]
            let order = try Order.order(rows, language: .english, caseOrder: .upperFirst) { total += 1 }
            XCTAssertEqual(order, [0, 1])
            return total - 2 * preparation
        }
        XCTAssertGreaterThan(try comparisonCost(4096), try comparisonCost(4))
    }

    func testExpiredBudgetAndCancelledTask() async throws {
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 1) {
            Thread.sleep(forTimeInterval: 0.005)
            // Observe the error here, before withTimeLimit checks on return.
            XCTAssertThrowsError(try Order.sortedIndices(of: [], language: .english)) { error in
                XCTAssertTrue(error is BarenTimeLimitError)
            }
        }) { error in
            XCTAssertTrue(error is BarenTimeLimitError)
        }
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try Order.sortedIndices(of: [["é"], ["あ"]], language: .japanese)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled sort returned a permutation")
        } catch is CancellationError {}
    }
}
