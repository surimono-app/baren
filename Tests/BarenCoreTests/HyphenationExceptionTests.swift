import Foundation
import XCTest
@testable import BarenCore

final class HyphenationExceptionTests: XCTestCase {
    private func compile(_ declarations: String, body: String = "X abcdefghijkl Z", measure: Int = 32) throws -> PageDocument {
        let source = #"\documentclass{proof}\parindent=0pt \textheight=240pt \textwidth="# + String(measure)
            + "pt " + declarations + #"\begin{document}\noindent "# + body + #"\end{document}"#
        return try Baren.compile(entry:"main.tex", files:["main.tex":source,
            "proof.cls":#"\renewcommand\normalsize{\fontsize{10}{12}\selectfont}"#])
    }

    private func lines(_ document: PageDocument) -> [String] {
        document.pages.flatMap { page in
            Dictionary(grouping: page.runs, by: \.ySP).sorted { $0.key < $1.key }
                .map { $0.value.map(\.text).joined() }
        }
    }

    func testReferenceLineChoicesAtDifferentMeasures() throws {
        let declaration = #"\def\entry{abc-def-ghi-jkl}\hyphenation{\entry}"#
        XCTAssertEqual(try lines(compile(declaration, measure: 25)), ["X","abc-","def-","ghijkl","Z"])
        XCTAssertEqual(try lines(compile(declaration, measure: 32)), ["X","abcdef-","ghijkl","Z"])
        XCTAssertEqual(try lines(compile(declaration, measure: 88)), ["XabcdefghijklZ"])
    }

    func testExceptionsAreGlobalCaseFoldedAndMayBeReplacedByAnUnbrokenWord() throws {
        let first = #"{\hyphenation{ABC-DEF-GHI-JKL}}"#
        let broken = try lines(compile(first, body: "X Abcdefghijkl Z"))
        XCTAssertTrue(broken.contains { $0.hasSuffix("-") })
        XCTAssertEqual(broken.joined().replacingOccurrences(of: "-", with: ""), "XAbcdefghijklZ")
        let unbroken = try lines(compile(first + #"\hyphenation{abcdefghijkl}"#))
        XCTAssertTrue(unbroken.contains { $0.contains("abcdefghijkl") })
        XCTAssertFalse(unbroken.joined().contains("-"))
    }

    func testMarginsFirstWordAndUnselectedBreaks() throws {
        let blocked = try lines(compile(#"\hyphenation{a-bcdefghij-kl}"#, measure: 22))
        XCTAssertFalse(blocked.joined().contains("-"))
        let initial = try lines(compile(#"\hyphenation{abc-def-ghi-jkl}"#, body: "abcdefghijkl X", measure: 22))
        XCTAssertFalse(initial.joined().contains("-"))
        let linked = try compile(#"\hyphenation{abc-def-ghi-jkl}"#, body: #"X \href{https://example.test}{abcdefghijkl.} Z"#)
        let discretionary = try XCTUnwrap(linked.pages.flatMap(\.runs).first { $0.text == "-" })
        XCTAssertEqual(discretionary.link, "https://example.test")
        XCTAssertEqual(lines(linked).joined().replacingOccurrences(of: "-", with: ""), "Xabcdefghijkl.Z")
    }

    func testRejectUnsupportedExceptionAlphabetAtSource() {
        XCTAssertThrowsError(try compile(#"\hyphenation{a1b}"#)) {
            XCTAssertEqual(($0 as? EngineDiagnostic)?.point.file, "main.tex")
        }
    }
}
