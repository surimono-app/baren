import XCTest
@testable import BarenCore

final class SavedExplSyntaxTests: XCTestCase {
    func testSavingOffWhileInactiveKeepsTheEmptyCommand() throws {
        try check(#"\let\stop\ExplSyntaxOff\ExplSyntaxOn\stop"#, "11,11,9,32")
        try check(#"\protected\long\def\emptyoff{}\ifx\ExplSyntaxOff\emptyoff\else\bad\fi"#, "8,12,10,13")
    }

    func testSavingOffWhileActiveCapturesTheOriginalValues() throws {
        try check(#"\catcode95=12 \endlinechar=-1 \ExplSyntaxOn\let\stop\ExplSyntaxOff\ExplSyntaxOff\catcode95=11 \endlinechar=42 \stop"#,
                  "12,12,10,-1")
        try check(#"{\catcode58=11 \ExplSyntaxOn\global\let\stop\ExplSyntaxOff}\ExplSyntaxOn\stop"#,
                  "8,11,10,13")
    }

    func testRestoringAnOldDefinitionEndsTheCurrentActivation() throws {
        try check(#"\ExplSyntaxOn\let\stop\ExplSyntaxOff\ExplSyntaxOff\catcode95=12 \ExplSyntaxOn\stop\ExplSyntaxOff"#,
                  "8,12,10,13")
        try check(#"\ExplSyntaxOn\let\stop\ExplSyntaxOff\ExplSyntaxOff\catcode95=12 \ExplSyntaxOn\stop\catcode58=11 \ExplSyntaxOn\ExplSyntaxOff"#,
                  "8,11,10,13")
    }

    func testIfxDistinguishesDefinitionsByCapturedValues() throws {
        try check(#"\ExplSyntaxOn\let\stop\ExplSyntaxOff\ExplSyntaxOn\ifx\stop\ExplSyntaxOff\else\bad\fi\ExplSyntaxOff\ExplSyntaxOn\ifx\stop\ExplSyntaxOff\else\bad\fi"#,
                  "11,11,9,32")
        try check(#"\ExplSyntaxOn\let\stop\ExplSyntaxOff\ExplSyntaxOff\endlinechar=33 \ExplSyntaxOn\ifx\stop\ExplSyntaxOff\bad\fi"#,
                  "11,11,9,32")
    }

    func testMacroReferenceUsesTheCurrentDefinition() throws {
        try check(#"\def\stop{\ExplSyntaxOff}\ExplSyntaxOn\stop"#, "8,12,10,13")
        try check(#"\ExplSyntaxOn\cs_set_eq:NN\stop\ExplSyntaxOff\ExplSyntaxOff\catcode58=11 \stop"#, "8,12,10,13")
    }

    func testGroupRestoresBothTheSyntaxAndItsSavedCommand() throws {
        try check(#"\let\stop\ExplSyntaxOff{\ExplSyntaxOn}\ifx\stop\ExplSyntaxOff\else\bad\fi"#, "8,12,10,13")
        try check(#"\ExplSyntaxOn{\ExplSyntaxOff\catcode58=11 \ExplSyntaxOn}\ExplSyntaxOff"#, "8,12,10,13")
    }

    func testOnlyTheFirstAssignmentConsumesTheGlobalPrefixOrHook() throws {
        try check(#"{\catcode9=12 \catcode95=12 \ExplSyntaxOn\global\use:e{\relax}\ExplSyntaxOff}\ifnum\catcode9=12\relax\else\bad\fi"#,
                  "8,12,10,13")
        let action = #"\def\see{\ifnum\catcode9=10\relax\else\bad\fi\ifnum\catcode32=9\relax\else\bad\fi}"#
        try check(action + #"\ExplSyntaxOn\afterassignment\see\ExplSyntaxOff"#, "8,12,10,13")
    }

    func testPackageRestoresTheCallerButOrdinaryInputSharesItsState() throws {
        let source = #"""
        \documentclass{probe}
        \catcode95=12 \ExplSyntaxOn\let\quit\ExplSyntaxOff
        \usepackage{sample}
        \message{P(\the\catcode95,\the\endlinechar)}
        \ExplSyntaxOff
        \message{Q(\the\catcode95,\the\endlinechar)}
        \ExplSyntaxOn\input{sample.tex}
        \message{R(\the\catcode95,\the\endlinechar)}
        \begin{document}Z\end{document}
        """#
        let subfile = #"\message{I(\the\catcode95,\the\endlinechar)}\quit"#
        let files = ["main.tex": source, "probe.cls": "", "sample.sty": subfile, "sample.tex": subfile]
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["I(12,13)", "P(11,32)", "Q(12,13)", "I(11,32)", "R(12,13)"])
        }
    }

    private func check(_ body: String, _ expected: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        {\#(body)\message{C(\the\catcode95,\the\catcode58,\the\catcode32,\the\endlinechar)}}
        \noindent Z
        \end{document}
        """#
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["C(\(expected))"], body, file: file, line: line)
        }
    }
}
