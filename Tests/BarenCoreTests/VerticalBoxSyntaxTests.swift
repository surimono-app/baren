import XCTest
@testable import BarenCore

final class VerticalBoxSyntaxTests: XCTestCase {
    func testExplSyntaxOnAtTheTopOfABox() throws {
        try check(#"\ExplSyntaxOn\def\test_fn:n#1{#1}\noindent\test_fn:n{A}\par\ExplSyntaxOff"#)
    }

    func testSyntaxChangesBeforeReadingTheNextControlWord() throws {
        try check(#"\ExplSyntaxOn\sample_fn:\par"#,
                  setup: #"\ExplSyntaxOn\def\sample_fn:{\noindent A}\ExplSyntaxOff"#)
        try check(#"\ExplSyntaxOn\ExplSyntaxOff\sample:\par"#,
                  setup: #"\def\sample:{\noindent A}"#)
    }

    func testLiveLineEndingsUseTheLocalSyntax() throws {
        try check(#"""
        \ExplSyntaxOn
        \def\x{A
        B}\def\y{AB}
        \ifx\x\y\else\bad\fi
        \ExplSyntaxOff
        \def\x{A
        B}\def\y{A B}
        \ifx\x\y\noindent A\else\bad\fi
        """#)
    }

    func testExplSyntaxOffInVerticalModeRestoresTheSavedCatcodes() throws {
        try check(#"\ExplSyntaxOn\ExplSyntaxOn\ExplSyntaxOff\ifnum\catcode95=8\relax\noindent A\else\bad\fi"#)
        try check(#"\ExplSyntaxOff\ifnum\catcode58=12\relax\noindent A\else\bad\fi"#)
    }

    func testSwitchesCanBeInvokedThroughSavedCommandsAndMacros() throws {
        try check(#"\enable\def\t_f:n#1{#1}\noindent\t_f:n{A}\par\disable"#,
                  setup: #"\let\enable\ExplSyntaxOn\def\disable{\ExplSyntaxOff}"#)
        try check(#"\enable\disable\ifnum\catcode95=11\relax\noindent A\else\bad\fi"#,
                  setup: #"\let\enable\ExplSyntaxOn\let\disable\ExplSyntaxOff"#)
    }

    func testClosingABoxRestoresTheOuterSyntax() throws {
        try check(#"\ExplSyntaxOn\ifnum\catcode95=11\relax\noindent A\else\bad\fi"#)
        try check(#"\ExplSyntaxOff\ifnum\catcode95=8\relax\noindent A\else\bad\fi"#,
                  setup: #"\ExplSyntaxOn"#)
    }

    func testChangingSyntaxContributesNoVerticalMaterial() throws {
        try check(#"\ExplSyntaxOn\ExplSyntaxOff"#, height: 0)
        try check(#"\begingroup\ExplSyntaxOn\endgroup\ifnum\catcode58=12\relax\else\bad\fi"#, height: 0)
    }

    func testRestrictedChangesAreConfinedToTheInnerGroup() throws {
        try check(#"\noindent A\par\begingroup\ExplSyntaxOn\endgroup\ifnum\catcode95=8\relax\else\bad\fi"#)
    }

    private func check(_ body: String, setup: String = "", height: Int = 447_828,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \font\F=cmr10\F
        \#(setup)
        \edef\before{\the\catcode95,\the\catcode58,\the\catcode32,\the\endlinechar}
        \setbox0=\vbox{\#(body)}
        \edef\after{\the\catcode95,\the\catcode58,\the\catcode32,\the\endlinechar}
        \ifx\before\after\else\bad\fi
        \ExplSyntaxOff
        \message{H(\number\ht0)}\box0\noindent Z
        \end{document}
        """#
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["H(\(height))"], body, file: file, line: line)
        }
    }
}
