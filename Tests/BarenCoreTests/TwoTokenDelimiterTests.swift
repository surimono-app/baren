import XCTest
@testable import BarenCore

final class TwoTokenDelimiterTests: XCTestCase {
    private func input(_ text: String) -> [TeXToken] {
        text.unicodeScalars.enumerated().map { offset, c in
            let cat = c == "{" ? 1 : (c == "}" ? 2 : 11)
            return TeXToken(symbol: .character(c, cat), point: SourcePoint(file: "pair.tex", line: 4, column: offset + 1))
        }
    }

    private func job(_ text: String) -> EngineJob {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        engine.frames = [TeXFrame(input(text))]
        engine.restrictedScanDepth = 1
        return engine
    }

    func testOverlappingPairsAndLongerBordersLeaveTheNextTokenOnTheInput() throws {
        // Record how many individual reads each literal run saves.
        // Inside braces the delimiter itself is part of the run.
        for (text, delimiter, expected, groupedSaving) in [
            ("aaabX", "ab", "aa", 0), ("baaX", "aa", "b", 0), ("abbbaX", "ba", "abb", 0),
            ("a{ab}aabX", "ab", "a{ab}a", 1), ("{ab}abX", "ab", "ab", 1),
            ("{ababa}abX", "ab", "ababa", 4),
            ("aaababX", "aabab", "a", 0), ("ababababacX", "ababac", "abab", 0)
        ] {
            let engine = job(text)
            let values = try engine.delimitedArgument(input(delimiter), allowParagraph: false)
            XCTAssertEqual(values.map(\.symbol), input(expected).map(\.symbol), text)
            let consumed = text.count - 1
            XCTAssertEqual(engine.steps, consumed - groupedSaving + (delimiter.count > 2 ? delimiter.count : 0), text)
            XCTAssertEqual(engine.point.column, consumed, text)
            XCTAssertEqual(try engine.raw()?.symbol, .character("X", 11), text)
        }
    }

    func testMatchingUsesCategoryAndDoesNotConsumeAnUnobservedSecondToken() throws {
        let engine = job("ababX")
        var values = input("aba")
        values[1].symbol = .character("b", 12)
        values[1].protected = true
        engine.frames = [TeXFrame(Array(input("ababX").dropFirst(3))), TeXFrame(values)]
        let result = try engine.delimitedArgument(input("ab"), allowParagraph: false)
        XCTAssertEqual(result.map(\.symbol), [.character("a", 11), .character("b", 12)])
        XCTAssertTrue(result[1].protected)
        XCTAssertEqual(result[1].point, values[1].point)
        XCTAssertEqual(try engine.raw()?.symbol, .character("X", 11))

        let bounded = job("abX")
        bounded.steps = EngineJob.baseStepLimit - 2
        XCTAssertThrowsError(try bounded.delimitedArgument(input("ab"), allowParagraph: true)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(bounded.frames.last?.cursor, 1)
        XCTAssertEqual(bounded.point.column, 1)
    }
}
