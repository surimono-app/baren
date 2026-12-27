import XCTest
@testable import BarenCore

final class ExplNonLongSetterTests: XCTestCase {
    func testConstructedNameSetterSurvivesExpandedDefinitions() throws {
        let source = #"""
        \documentclass{probe}
        \ExplSyntaxOn
        \protected\def\reference{\exp_args:Nc\cs_set_nopar:Npe}
        \typeout{SETTER:meaning=\ifx\reference\cs_set_nopar:cpe Y\else N\fi}
        \edef\saved{\cs_set_nopar:cpe}
        \def\expected{\cs_set_nopar:cpe}
        \typeout{SETTER:held=\ifx\saved\expected Y\else N\fi}
        \def\marker{A}
        \saved{sample:n}#1{\marker/#1}
        \def\marker{B}
        \typeout{SETTER:before=\sample:n{x}}
        \begingroup
          \let\cs_set_nopar:Npe\def
          \saved{sample:n}#1{\marker/#1}
          \def\marker{C}
          \typeout{SETTER:inner=\sample:n{x}}
        \endgroup
        \typeout{SETTER:after=\sample:n{y}}
        \ExplSyntaxOff
        \begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                                  engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("SETTER:") }, [
                "SETTER:meaning=Y", "SETTER:held=Y", "SETTER:before=A/x", "SETTER:inner=C/x", "SETTER:after=A/y"
            ], profile.rawValue)
        }
    }

    func testRegeneratingTheVariantPreservesItsMeaning() throws {
        let source = #"""
        \documentclass{baren}
        \ExplSyntaxOn
        \cs_generate_variant:Nn\cs_set_nopar:Npe{c}
        \protected\def\reference{\exp_args:Nc\cs_set_nopar:Npe}
        \typeout{SAME=\ifx\reference\cs_set_nopar:cpe Y\else N\fi}
        \ExplSyntaxOff
        \begin{document}\end{document}
        """#
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages, ["SAME=Y"])
    }

    func testGeneratedFunctionStillRejectsParagraphs() {
        let source = #"""
        \documentclass{baren}
        \begin{document}
        \ExplSyntaxOn
        \cs_set_nopar:cpe{sample:n}#1{#1}
        \sample:n{A\par B}
        \ExplSyntaxOff
        \end{document}
        """#
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertTrue(String(describing: error).contains("Paragraph ended"), String(describing: error))
        }
    }
}
