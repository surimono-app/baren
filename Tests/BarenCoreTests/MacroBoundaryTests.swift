import XCTest
@testable import BarenCore

final class MacroBoundaryTests: XCTestCase {
    private func probe(_ text: String) throws -> [String] {
        try TeXEngine.evaluate(entry: "probe.tex", files: ["probe.tex": text]).messages
    }

    func testFailedPartialDelimiterContainingParMayBeKeptInAShortArgument() throws {
        let messages = try probe(#"""
        \def\scan#1X\par Y{\message{[\detokenize{#1}]}}
        \scan AX\par ZX\par Y
        \scan AXX\par Y
        """#)
        XCTAssertEqual(messages, [#"[AX\par Z]"#, "[AX]"])
    }

    func testShortArgumentsStopAtFirstUnmatchedParEvenWithoutClosingDelimiter() {
        for source in [
            "\\def\\go#1!{x}\n\\go a\\par\nrest",
            "\\def\\go#1{x}\n\\go {a\\par\nrest",
            "\\def\\go#1X\\par Y{x}\n\\go a\\par\nrest",
            "\\def\\go#1!{x}\n\\go {a\\par\nrest",
        ] {
            XCTAssertThrowsError(try probe(source)) { failure in
                let diagnostic = failure as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point.line, 2)
                XCTAssertTrue(diagnostic?.reason.contains("Paragraph ended") == true)
            }
        }
    }

    func testParameterNumbersMustBeOtherCharacterTokens() {
        let source = #"\catcode49=11 \def\bad#1{X}"#
        XCTAssertThrowsError(try probe(source)) {
            XCTAssertTrue(String(describing: $0).contains("numbered in order"))
        }
        // Parameter text is tokenized while '1' is still category 12. Only the
        // replacement's digit, supplied as a pretokenized argument, is category 11.
        let replacement = #"\def\make#1{\def\bad##1{###1}}\catcode49=11 \make 1"#
        XCTAssertThrowsError(try probe(replacement)) {
            XCTAssertTrue(String(describing: $0).contains("parameter in macro definition"))
        }
    }

    func testLetEqualsUsesTheOtherCategoryAndFreezesTheMeaning() throws {
        let messages = try probe(#"""
        {\catcode61 11 \let\eq =\relax\message{[\meaning\eq]}}
        {\catcode61 13 \def={first}\let\eq =\def={second}\message{[\eq]}}
        """#)
        XCTAssertEqual(messages, ["[the letter =]", "[first]"])
    }
}
