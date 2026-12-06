import XCTest
@testable import BarenCore

final class ExtendedTokenTextTests: XCTestCase {
    private func evaluate(_ text: String) throws -> [String] {
        try Baren.compile(entry: "main.tex", files: ["main.tex": text]).messages
    }

    func testVersionAsQuantityAndRevisionAsExpansionIncludingAliases() throws {
        let messages = try evaluate(#"""
        \let\ver\eTeXversion \let\rev\eTeXrevision
        \message{V:[\the\ver][\number\ver][\rev][\meaning\ver][\meaning\rev]}
        \edef\answer{\ifnum\numexpr\ver+1\relax=3 yes\else no\fi}
        \message{C:[\answer]}\bye
        """#)
        XCTAssertTrue(messages.contains(#"V:[2][2][.6][\eTeXversion][\eTeXrevision]"#))
        XCTAssertTrue(messages.contains("C:[yes]"))
    }

    func testDetokenizeAndUnexpandedMatchExtendedInitex() throws {
        let messages = try evaluate(#"""
        \catcode126=13 \def~{T}\def\foo{A}
        \message{D1:[\detokenize{a\foo b\!~ #1  {x}}]}
        \message{U1:[\unexpanded{a\foo b\!~ #1  {x}}]}
        \edef\save{\unexpanded{\foo}}\def\foo{B}\message{U2:[\save][\meaning\save]}
        \edef\hash{\detokenize{#1}}\message{D2:[\hash][\meaning\hash]}
        \edef\rest{\unexpanded{##1}}\message{U3:[\meaning\rest]}
        \escapechar=-1 \message{D3:[\detokenize{\foo\!~}]}\bye
        """#)
        for expected in [#"D1:[a\foo b\!~ ##1 {x}]"#, #"U1:[a\foo b\!~ ##1 {x}]"#,
                         #"U2:[B][macro:->\foo ]"#, "D2:[##1][macro:->##1]", "U3:[macro:->####1]",
                         "D3:[foo !~]"] {
            XCTAssertTrue(messages.contains(expected), expected)
        }
    }

    func testGeneralTextNeedsARealOpeningBraceAndPreservesCategories() throws {
        let messages = try evaluate(#"""
        \def\start{\bgroup}\let\u\unexpanded
        \def\a{A}\edef\later{\u\relax\start\a}}\def\a{B}
        \def\first#1#2\endtag{\ifcat#1aLETTER\else OTHER\fi}
        \message{TEST:[\later][\expandafter\first\detokenize{ab}\endtag]}\bye
        """#)
        XCTAssertTrue(messages.contains("TEST:[B][OTHER]"))
        XCTAssertThrowsError(try evaluate(#"\message{\detokenize x}\bye"#))
    }
}

extension ExtendedTokenTextTests {
    func testVirtualInputUsesCurrentCatcodesAndInjectsEveryEOFExactlyOnce() throws {
        let messages = try evaluate(#"""
        \everyeof{\message{EOF}}
        \def\cmd{\def\fresh{YES}}
        \endlinechar=-1 \scantokens\expandafter{\cmd}
        \message{RESULT:[\fresh]}
        \scantokens{\message{ONE}\endinput}
        {\everyeof{\message{INNER}}\scantokens{\message{TWO}}}
        \scantokens{}\bye
        """#)
        XCTAssertEqual(messages, ["EOF", "RESULT:[YES]", "ONE", "TWO", "INNER", "EOF"])
    }
}

extension ExtendedTokenTextTests {
    func testNoexpandSkipsExpandablePrimitivesDuringExecution() throws {
        let input = #"\documentclass{baren}\begin{document}\noindent\noexpand\detokenize{A}\noexpand\unexpanded{B}\noexpand\scantokens{C}\noexpand\eTeXrevision D\end{document}"#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex":input])
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "ABCD")
    }
}
