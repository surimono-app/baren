import XCTest
@testable import BarenCore

final class CaseExclusionTests: XCTestCase {
    private func bodyText(_ body: String, preamble: String = "") throws -> String {
        let source = #"\documentclass{baren}"# + preamble + #"\begin{document}\noindent"# + body + #"\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        return document.pages.flatMap(\.runs).filter { $0.role == "body" || $0.role == "math" }.map(\.text).joined()
    }

    func testDefaultAndRegisteredCommandsKeepTheBracedArgument() throws {
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\NoCaseChange{eBay}z}"#), "AeBayZ")
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\Keep{b{Cd}e}z}"#,
                                   preamble: #"\protected\def\Keep#1{#1}\AddToNoCaseChangeList{\Keep}"#), "AbCdeZ")
    }

    func testRegistrationIsLocalAndMacrosInsideExcludedArgumentStayLate() throws {
        XCTAssertEqual(try bodyText(#"{\AddToNoCaseChangeList{\Keep}\MakeUppercase{a\Keep{eBay}z}}\MakeUppercase{a\Keep{eBay}z}"#,
                                   preamble: #"\protected\def\Keep#1{#1}"#), "AeBayZAEBAYZ")
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\Keep{\word}z}"#,
                                   preamble: #"\def\word{cAmEl}\def\Keep#1{#1}\AddToNoCaseChangeList{\Keep}"#), "AcAmElZ")
    }

    func testOptionalPrefixAndInnerCaseOverrideMatchKernel() throws {
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\Keep[option]{MiXeD}z}"#,
                                   preamble: #"\protected\def\Keep[#1]#2{#1/#2}\AddToNoCaseChangeList{\Keep}"#), "AOPTION/MiXeDZ")
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\NoCaseChange{MiXeD\MakeLowercase{LOWER}}z}"#), "AMiXeDlowerZ")
    }

    func testMathDelimitersPreserveFormulaTokensAndMacros() throws {
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a$x+y$b}"#), "Ax+yB")
        XCTAssertEqual(try bodyText(#"\MakeLowercase{A\(X+Y\)B}"#), "aX+Yb")
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a\ensuremath{x+y}b}"#), "Ax+yB")
        XCTAssertEqual(try bodyText(#"\MakeUppercase{a$\formula$\NoCaseChange{eBay}b}"#,
                                   preamble: #"\def\formula{x+y}"#), "Ax+yeBayB")
    }
}
