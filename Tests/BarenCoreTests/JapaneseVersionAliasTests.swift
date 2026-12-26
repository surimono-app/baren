import XCTest
@testable import BarenCore

final class JapaneseVersionAliasTests: XCTestCase {
    private func messages(_ source: String, _ profile: BarenEngineProfile) throws -> [String] {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                               engineProfile: profile).messages
    }

    func testFormatAliasesMatchTheirPrimitivesBeforeClassLoading() throws {
        let source = #"""
        \ExplSyntaxOn
        \def\check#1#2#3#4{
          \ifdefined#2
            \typeout{\ifcsname tex_#3:D\endcsname Y\else N\fi/\ifx#1#2Y\else N\fi/\ifpdfprimitive#1Y\else N\fi/\ifpdfprimitive#2Y\else N\fi/\meaning#2/#4#2}
          \else\typeout{absent}\fi}
        \check\ptexversion\tex_ptexversion:D{ptexversion}{\number}
        \check\ptexminorversion\tex_ptexminorversion:D{ptexminorversion}{\the}
        \check\ptexrevision\tex_ptexrevision:D{ptexrevision}{}
        \check\epTeXversion\tex_epTeXversion:D{epTeXversion}{\number}
        \check\uptexversion\tex_uptexversion:D{uptexversion}{\the}
        \check\uptexrevision\tex_uptexrevision:D{uptexrevision}{}
        \ExplSyntaxOff
        """#
        let values = [#"\ptexversion/4"#, #"\ptexminorversion/1"#, #"\ptexrevision/.1"#,
                      #"\epTeXversion/230214"#, #"\uptexversion/1"#, #"\uptexrevision/.30"#]
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile), values.map { "Y/Y/Y/N/" + $0 }, profile.rawValue)
        }
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertEqual(try messages(source, profile), Array(repeating: "absent", count: 6), profile.rawValue)
        }
    }

    func testProtectionAndExpansionUseTheSavedVersionMeanings() throws {
        let source = #"""
        \ExplSyntaxOn
        \typeout{\expandafter\meaning\noexpand\tex_uptexrevision:D}
        \typeout{\expandafter\meaning\noexpand\tex_uptexversion:D}
        {\def\uptexrevision{x}\edef\p{\tex_uptexrevision:D}\typeout{\p}}
        \typeout{\expandafter\meaning\noexpand\tex_ptexrevision:D}
        \typeout{\expandafter\meaning\noexpand\tex_ptexminorversion:D}
        {\def\ptexrevision{x}\edef\p{\tex_ptexrevision:D}\typeout{\p}}
        \ExplSyntaxOff
        """#
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile),
                           [#"\relax"#, #"\uptexversion"#, ".30", #"\relax"#, #"\ptexminorversion"#, ".1"],
                           profile.rawValue)
        }
    }

    func testSavedMeaningsAreIndependentAndClassLoadingDoesNotResetThem() throws {
        let source = #"""
        \ExplSyntaxOn
        \begingroup
          \let\saved\tex_uptexversion:D
          \def\uptexversion{shadow}
          \typeout{\uptexversion/\the\tex_uptexversion:D}
          \let\uptexversion\tex_uptexversion:D
          \def\tex_uptexversion:D{changed}
          \typeout{\ifpdfprimitive\uptexversion Y\else N\fi/\the\uptexversion/\tex_uptexversion:D/\the\saved}
        \endgroup
        \typeout{\ifx\uptexversion\tex_uptexversion:D Y\else N\fi/\the\tex_uptexversion:D}
        \let\beforeclass\tex_uptexrevision:D
        \def\tex_uptexrevision:D{changed}
        \ExplSyntaxOff
        \documentclass{probe}
        \ExplSyntaxOn
        \typeout{\tex_uptexrevision:D/\beforeclass/\uptexrevision}
        \ExplSyntaxOff
        \begin{document}X\end{document}
        """#
        for profile in [BarenEngineProfile.upTeX, .pTeX] {
            XCTAssertEqual(try messages(source, profile),
                           ["shadow/1", "Y/1/changed/1", "Y/1", "changed/.30/.30"], profile.rawValue)
        }
    }
}
