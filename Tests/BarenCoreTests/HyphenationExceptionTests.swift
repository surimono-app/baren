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

    func testSelectedStockHyphensUseThePreBreakPairKern() throws {
        // pdfTeX DVI, ptmr7t at 10pt. Automatic hyphenation reshapes
        // the prefix with "-", whereas \- supplies a separate list.
        func document(_ body: String, width: Int = 21) throws -> PageDocument {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \lefthyphenmin=2\righthyphenmin=3
            \hyphenation{er-ror af-ter-noon er-er-er-er-er-er}
            \pretolerance=-1 \tolerance=10000 \hyphenpenalty=-50 \finalhyphendemerits=0
            \rightskip=0pt plus 1fil \hsize=\#(width)pt
            \font\Demo=ptmr7t at 10pt \Demo
            \#(body)\end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        func kerns(_ doc: PageDocument) -> [Int64] {
            let runs = doc.pages.flatMap(\.runs)
            return zip(runs, runs.dropFirst()).compactMap { previous, current in
                guard current.text == "-" else { return nil }
                XCTAssertEqual(previous.ySP, current.ySP)
                XCTAssertEqual(current.advanceSP, 218232)
                return current.xSP - previous.xSP - previous.advanceSP
            }
        }
        XCTAssertEqual(try kerns(document(#"\noindent A error\par"#)), [-13104])
        XCTAssertEqual(try kerns(document(#"\noindent A afternoon\par"#)), [0, -13104])
        XCTAssertEqual(try kerns(document(#"\noindent A erererererer\par"#)), [-13104, -13104])
        XCTAssertEqual(try kerns(document(#"\setbox0=\vbox{\noindent A error\par}\unvbox0"#)), [-13104])
        XCTAssertEqual(try kerns(document(#"\noindent A er\-ror\par"#)), [0])
        let justified = try document(#"\rightskip=0pt \noindent A error\par"#)
        let runs = justified.pages.flatMap(\.runs)
        let start = try XCTUnwrap(runs.first)
        let hyphen = try XCTUnwrap(runs.first { $0.text == "-" })
        XCTAssertEqual(hyphen.xSP + hyphen.advanceSP - start.xSP, 21 * 65536)

        let unbroken = try document(#"\hyphenpenalty=50 \noindent A error\par"#, width: 60)
        XCTAssertEqual(lines(unbroken), ["Aerror"])
        let line = unbroken.pages.flatMap(\.runs)
        let first = try XCTUnwrap(line.first)
        let last = try XCTUnwrap(line.last)
        XCTAssertEqual(last.xSP + last.advanceSP - first.xSP, 1910360)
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
