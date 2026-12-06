import XCTest
@testable import BarenCore

final class RunningHeadSpacingTests: XCTestCase {
    private func position(ofLastWordIn mark: String, preamble: String = "", body: String = "") throws -> Int64 {
        let source = #"\documentclass{baren}\makeatletter\def\ps@headings{\def\@oddhead{{\slshape\rightmark}\hfil\thepage}}\makeatother\pagestyle{headings}"#
            + preamble + #"\begin{document}"# + body + #"\markright{"# + mark + "}Alpha." + #"\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        return try XCTUnwrap(document.pages.first?.runs.first { $0.role == "header" && $0.text == "B" }).xSP
    }

    func testControlSpaceAndUppercaseKeepNormalGlueAfterSentencePunctuation() throws {
        let twoControl = try position(ofLastWordIn: #"1.\ \ B"#)
        let ordinaryControl = try position(ofLastWordIn: #"1. \ B"#)
        let controlOrdinary = try position(ofLastWordIn: #"1.\ \space B"#)
        let twoOrdinary = try position(ofLastWordIn: #"1. \space B"#)
        XCTAssertEqual(ordinaryControl - twoControl, 72_818)
        XCTAssertEqual(controlOrdinary, ordinaryControl)
        XCTAssertEqual(twoOrdinary - ordinaryControl, 72_818)
        XCTAssertEqual(try position(ofLastWordIn: #"\MakeUppercase{1. \ b}"#), ordinaryControl)
        XCTAssertEqual(try position(ofLastWordIn: #"A. \ B"#), try position(ofLastWordIn: #"A.\ \ B"#))
    }

    func testStandardOutputRoutineSelectsPunctuationSpacingFromPreamble() throws {
        let mark = #"1. \ B"#
        let normal = try position(ofLastWordIn: mark)
        let french = try position(ofLastWordIn: mark, preamble: #"\frenchspacing"#)
        XCTAssertEqual(normal - french, 72_818)
        XCTAssertEqual(try position(ofLastWordIn: mark, body: #"\frenchspacing"#), normal)
        XCTAssertEqual(try position(ofLastWordIn: mark, preamble: #"\frenchspacing"#, body: #"\nonfrenchspacing"#), french)
    }
}
