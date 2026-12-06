import XCTest
@testable import BarenCore

final class IndexStyleTests: XCTestCase {
    func testExplicitRangesKeepEndpointsAndPageNumbering() throws {
        let index = #"""
        \indexentry{x}{1}
        \indexentry{x|(}{2}
        \indexentry{x}{4}
        \indexentry{x|)}{7}
        \indexentry{x}{8}
        \indexentry{x|(textbf}{i}
        \indexentry{x|)textbf}{ii}
        \indexentry{x}{A-1}
        \indexentry{x}{A-2}
        \indexentry{x}{A-3}
        """#
        let out = try BackOfBookIndex.generate(index)
        XCTAssertTrue(out.contains(#"\item x, \textbf{i--ii}, 1--8, A-1--A-3"#), out)
    }

    func testCustomSyntaxCollationAndPrintedUnicode() throws {
        let style = #"""
        actual '='
        level '>'
        quote '&'
        page_compositor "/"
        page_precedence "nraRA"
        headings_flag 1
        heading_prefix "["
        heading_suffix "]"
        delim_1 ": "
        """#
        let input = #"""
        \indexentry{Ibaraki=茨城県>Kita=北茨城市}{iii}
        \indexentry{Ibaraki=茨城県>Kita=北茨城市}{A/3}
        \indexentry{Ibaraki=茨城県>Kita=北茨城市}{1}
        \indexentry{Q=昔&>今|see{現在}}{2}
        """#
        let result = try BackOfBookIndex.generate(input, style: style)
        XCTAssertTrue(result.contains("[I]"))
        XCTAssertTrue(result.contains(#"\subitem 北茨城市: 1, iii, A/3"#))
        XCTAssertTrue(result.contains(#"\item 昔>今, \see{現在}{2}"#))
    }

    func testQuotesRespectAnOddNumberOfBackslashesAndTeXBraces() throws {
        let input = #"""
        \indexentry{G@G\"odel}{1}
        \indexentry{K@{A\}B}}{1}
        \indexentry{T@X\\"!Y}{1}
        """#
        let output = try BackOfBookIndex.generate(input)
        XCTAssertTrue(output.contains(#"\item G\"odel, 1"#))
        XCTAssertTrue(output.contains(#"\item {A\}B}, 1"#))
        XCTAssertTrue(output.contains(#"\item X\\!Y, 1"#))
    }

    func testStyleHandshakeCacheAndValidation() throws {
        let input = #"\def\thepage{1}\makeindex\begin{document}X\index{Ash}\end{document}"#
        var cache = BarenCompilationCache()
        let files = ["main.tex": input]
        func generate(_ style: String) throws -> String? {
            try cache.compileProject(entry: "main.tex", files: files, indexStyle: style).auxiliary.files["main.ind"]
        }
        XCTAssertTrue(try XCTUnwrap(generate("headings_flag 1")).contains("\nA\n"))
        XCTAssertFalse(cache.reusedLastCompilation)
        _ = try generate("headings_flag 1")
        XCTAssertTrue(cache.reusedLastCompilation)
        XCTAssertTrue(try XCTUnwrap(generate("headings_flag -1")).contains("\na\n"))
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertThrowsError(try generate("unexpected 1")) { XCTAssertTrue(String(describing: $0).contains("style line 1")) }
        let decomposed = try XCTUnwrap(generate("delim_0 \"e\u{301}\""))
        let precomposed = try XCTUnwrap(generate("delim_0 \"é\""))
        XCTAssertFalse(cache.reusedLastCompilation)
        XCTAssertNotEqual(Array(decomposed.utf8), Array(precomposed.utf8))
    }

    func testMalformedRangesAndAmbiguousRanksReportSourceLines() {
        let first = #"\indexentry{x|(}{1-1}"# + "\n"
        for suffix in [#"\indexentry{x|)}{2-1}"#, #"\indexentry{x|(}{1-2}"#,
                       #"\indexentry{x|textbf}{1-2}"#] {
            XCTAssertThrowsError(try BackOfBookIndex.generate(first + suffix)) {
                XCTAssertTrue(String(describing: $0).contains("line 2:"))
            }
        }
        for input in [#"\indexentry{x}{10000}"# + "\n" + #"\indexentry{x}{a}"#,
                      #"\indexentry{x}{10000-1}"# + "\n" + #"\indexentry{x}{a-2}"#] {
            XCTAssertThrowsError(try BackOfBookIndex.generate(input)) {
                XCTAssertTrue(String(describing: $0).contains("Ambiguous mixed page-number rank"))
            }
        }
    }

    func testStyleAndOutputHaveExplicitBounds() {
        let index = #"\indexentry{x}{1}"#
        for invalid in ["line_max 0", #"quote '@'"#, #"keyword """#, #"page_precedence "rr""#,
                        "preamble \"abc", "preamble \"a\0b\"", String(repeating: " ", count: 65_537)] {
            XCTAssertThrowsError(try BackOfBookIndex.generate(index, style: invalid), invalid)
        }
        let many = (0..<1600).map { "\\indexentry{k\($0)}{1}" }.joined(separator: "\n")
        let huge = "item_0 \"" + String(repeating: "w", count: 1023) + "\""
        XCTAssertThrowsError(try BackOfBookIndex.generate(many, style: huge)) {
            XCTAssertTrue(String(describing: $0).contains("Generated index exceeds"))
        }
    }
}
