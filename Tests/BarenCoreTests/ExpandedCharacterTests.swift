import XCTest
@testable import BarenCore

final class ExpandedCharacterTests: XCTestCase {
    func check(_ source: String, _ expected: [String]) throws {
        let value = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":source])
        XCTAssertEqual(value.messages, expected)
    }

    func testCodesInControlWordsAndBeforeCategoryLookup() throws {
        try check(#"""
        \de^^66\word{OK}
        ^^5ctypeout{A=\wo^^72d}
        \typeout{B=^^41^^42^^63^^!}
        \typeout{C=^^5e^41}
        ^^25\unknown
        \typeout{D=last}^^0d\unknown
        """#, ["A=OK", "B=ABca", "C=A", "D=last"])
    }

    func testEscapedCarriageReturnRetainsItsOwnControlSequence() throws {
        try check(#"""
        \def^^5c^^0d{EOL}
        \typeout{RESULT=\ifx^^5c^^0d\ equal\else distinct\fi}
        """#, ["RESULT=distinct"])
    }

    func testPhysicalNewLineResetsScannerWithIgnoredEndlineCharacter() throws {
        try check(#"""
        \catcode13=9 %
        \immediate\write16{BAREN:a
          b}
        """#, ["BAREN:ab"])
    }

    func testDynamicCategoryAndSourceSpans() throws {
        try check(#"""
        \catcode`\!=7
        \typeout{A=!!61}
        {\catcode`\^=12 \typeout{B=^^61}}
        \typeout{C=^^61}
        """#, ["A=a", "B=^^61", "C=a"])
        let reader = TeXReader(file: "main.tex", text: #"\ab^^63^^21Z"#)
        let word = try XCTUnwrap(reader.next())
        let delimiter = try XCTUnwrap(reader.next())
        let final = try XCTUnwrap(reader.next())
        XCTAssertEqual(word.symbol, .control("abc"))
        XCTAssertEqual(delimiter.symbol.literal, "!")
        XCTAssertEqual(delimiter.point.column, 8)
        XCTAssertEqual(final.point.column, 12)
    }
}
