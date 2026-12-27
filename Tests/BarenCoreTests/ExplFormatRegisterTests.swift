import XCTest
@testable import BarenCore

final class ExplFormatRegisterTests: XCTestCase {
    private func check(_ source: String, _ expected: [String]) throws {
        let files = ["main.tex": source, "probe.cls": ""]
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            let result = try Baren.compileProject(entry: "main.tex", files: files, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("OBS:") }, expected, profile.rawValue)
        }
    }

    func testScratchNamesCannotBeRedeclared() {
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            for kind in ["int", "dim"] {
                for prefix in ["l_tmpa", "l_tmpb", "g_tmpa", "g_tmpb"] {
                    let name = "\\\(prefix)_\(kind)"
                    let source = "\\ExplSyntaxOn \\\(kind)_new:N \(name) \\ExplSyntaxOff"
                    let label = "\(profile.rawValue) \(name)"
                    XCTAssertThrowsError(try TeXEngine.evaluate(
                        entry: "main.tex", files: ["main.tex": source], engineProfile: profile
                    ), label) { error in
                        XCTAssertTrue(String(describing: error).contains("already defined: " + name),
                                      "\(label) \(error)")
                    }
                }
            }
        }
    }

    func testScratchRegisterNumbersAssignmentsAndRestoration() throws {
        try check(#"""
        \ExplSyntaxOn
        \def\values#1{\immediate\write16{OBS:#1=\the\l_tmpa_int/\the\l_tmpb_int/\the\g_tmpa_int/\the\g_tmpb_int}}
        \edef\allocated{\the\count10}
        \countdef\tempA=25\relax\countdef\tempB=26\relax\countdef\tempC=27\relax\countdef\tempD=28\relax
        \immediate\write16{OBS:identity=\ifx\tempA\l_tmpa_int Y\else N\fi\ifx\tempB\l_tmpb_int Y\else N\fi
         \ifx\tempC\g_tmpa_int Y\else N\fi\ifx\tempD\g_tmpb_int Y\else N\fi}
        \values{initial}
        \begingroup
        \count25=101\relax \count26=102\relax \count27=103\relax \count28=104\relax
        \immediate\write16{OBS:numbers=\the\l_tmpa_int/\the\l_tmpb_int/\the\g_tmpa_int/\the\g_tmpb_int}
        \let\saved\l_tmpa_int
        \def\l_tmpa_int{replaced}
        \int_set:Nn\saved{3*7+4}
        \int_set_eq:NN\l_tmpb_int\saved
        \immediate\write16{OBS:saved=\the\count25/\the\count26}
        \endgroup
        \values{after}
        \begingroup
         \int_set:Nn\l_tmpa_int{30+33}
         \def\hook{\immediate\write16{OBS:hook=\the\catcode63}}
         \afterassignment\hook\char_set_catcode_ignore:n{\l_tmpa_int}
         \int_set:Nn\g_tmpa_int{21}
         \int_gset:Nn\l_tmpb_int{-15}
         \int_gset_eq:NN\g_tmpb_int\g_tmpa_int
         \values{local}
        \endgroup
        \values{global}
        \immediate\write16{OBS:allocator=\number\numexpr\count10-\allocated\relax}
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#, [
            "OBS:identity=YYYY",
            "OBS:initial=0/0/0/0",
            "OBS:numbers=101/102/103/104",
            "OBS:saved=25/25",
            "OBS:after=0/0/0/0",
            "OBS:hook=9",
            "OBS:local=63/-15/21/21",
            "OBS:global=0/-15/0/21",
            "OBS:allocator=0"
        ])
    }

    func testPrimitiveAliasesSurviveRebindingAndRestoreOnGroupExit() throws {
        try check(#"""
        \documentclass{probe}
        \begin{document}
        \makeatletter\ExplSyntaxOn
        \def\Qout#1{\immediate\write16{OBS:#1}}
        \Qout{toks=\ifx\tex_toks:D\toks Y\else N\fi}
        \Qout{escape=\ifx\tex_escapechar:D\escapechar Y\else N\fi}
        \Qout{lc=\ifx\tex_lccode:D\lccode Y\else N\fi}
        \Qout{lower=\ifx\tex_lowercase:D\lowercase Y\else N\fi}
        \Qout{def=\ifx\tex_mathchardef:D\mathchardef Y\else N\fi}
        \ifdefined\ifpdfprimitive
          \Qout{primitive=\ifpdfprimitive\tex_toks:D Y\else N\fi}
        \fi
        \begingroup
          \let\toks\relax
          \let\escapechar\relax
          \let\lccode\relax
          \let\lowercase\relax
          \let\mathchardef\relax
          \def\Qdone{\Qout{hook=\the\tex_toks:D14}}
          \afterassignment\Qdone
          \tex_toks:D14={BLUE}
          \tex_toks:D15=\tex_toks:D14
          \Qout{register=\the\tex_toks:D15}
          \tex_escapechar:D=33\relax
          \Qout{escape=\string\Unknown}
          \tex_lccode:D66=110\relax
          \tex_lowercase:D{\def\Qword{BLUE}}
          \Qout{lower=\Qword}
          \tex_mathchardef:D\Qlimit=32767\relax
          \Qout{math=\number\Qlimit}
          \let\toks\tex_toks:D
          \ifdefined\ifpdfprimitive
            \Qout{restored=\ifpdfprimitive\toks Y\else N\fi}
          \fi
          \let\tex_toks:D\relax
          \Qout{shadowed=\ifx\tex_toks:D\toks Y\else N\fi}
        \endgroup
        \Qout{again=\ifx\tex_toks:D\toks Y\else N\fi}

        \ExplSyntaxOff\makeatother
        A\end{document}
        """#, [
            "OBS:toks=Y",
            "OBS:escape=Y",
            "OBS:lc=Y",
            "OBS:lower=Y",
            "OBS:def=Y",
            "OBS:primitive=N",
            "OBS:hook=BLUE",
            "OBS:register=BLUE",
            "OBS:escape=!Unknown",
            "OBS:lower=nlue",
            "OBS:math=32767",
            "OBS:restored=Y",
            "OBS:shadowed=N",
            "OBS:again=Y"
        ])
    }

    func testSavedLowercaseAndNewCountRemainIndependent() throws {
        try check(#"""
        \documentclass{probe}
        \begin{document}
        \ExplSyntaxOn
        \begingroup
         \let\saved\tex_lowercase:D
         \let\tex_lowercase:D\relax
         \let\lowercase\relax
         \let\tex_lccode_saved:D\tex_lccode:D
         \let\tex_lccode:D\relax
         \let\lccode\relax
         \tex_lccode_saved:D88=113\relax
         \saved{\def\result{X}}
         \immediate\write16{OBS:late=\result}
         \edef\start{\the\count10}
         \int_new:N\l_new_test_int
         \immediate\write16{OBS:delta=\number\numexpr\count10-\start\relax}
         \int_set:Nn\l_new_test_int{22+3}
         \int_set:Nn\l_tmpa_int{77}
         \immediate\write16{OBS:separate=\number\l_new_test_int/\number\count25}
        \endgroup
        \immediate\write16{OBS:group=\number\l_tmpa_int}
        \ExplSyntaxOff
        A\end{document}
        """#, [
            "OBS:late=q",
            "OBS:delta=1",
            "OBS:separate=25/77",
            "OBS:group=0"
        ])
    }

    func testScratchDimensionNumbersAssignmentsAndRestoration() throws {
        try check(#"""
        \ExplSyntaxOn
        \def\List#1{\immediate\write16{OBS:#1=\the\l_tmpa_dim/\the\l_tmpb_dim/\the\g_tmpa_dim/\the\g_tmpb_dim}}
        \edef\prev{\the\count11}
        \dimendef\Qa=16\relax \dimendef\Qb=17\relax
        \dimendef\Qc=18\relax \dimendef\Qd=19\relax
        \immediate\write16{OBS:match=\ifx\Qa\l_tmpa_dim Y\else N\fi\ifx\Qb\l_tmpb_dim Y\else N\fi
         \ifx\Qc\g_tmpa_dim Y\else N\fi\ifx\Qd\g_tmpb_dim Y\else N\fi}
        \List{initial}
        \def\after{\immediate\write16{OBS:after=\the\dimen16}}
        \begingroup
         \afterassignment\after\dim_set:Nn\l_tmpa_dim{1.5pt}
         \dimen17=2pt\relax \dimen18=3pt\relax \dimen19=4pt\relax
         \List{direct}
         \let\copy\l_tmpa_dim \def\l_tmpa_dim{replaced}
         \dim_set:Nn\copy{\dimen17+4pt}
         \immediate\write16{OBS:saved=\the\Qa/\l_tmpa_dim}
        \endgroup
        \List{restored}
        \begingroup
         \dim_set:Nn\g_tmpa_dim{-7pt}
         \dim_gset_eq:NN\l_tmpb_dim\g_tmpa_dim
         \dim_gset:Nn\g_tmpb_dim{2.5pt}
         \List{local}
        \endgroup
        \List{global}
        \immediate\write16{OBS:delta=\number\numexpr\count11-\prev\relax}
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#, [
            "OBS:match=YYYY",
            "OBS:initial=0.0pt/0.0pt/0.0pt/0.0pt",
            "OBS:after=1.5pt",
            "OBS:direct=1.5pt/2.0pt/3.0pt/4.0pt",
            "OBS:saved=6.0pt/replaced",
            "OBS:restored=0.0pt/0.0pt/0.0pt/0.0pt",
            "OBS:local=0.0pt/-7.0pt/-7.0pt/2.5pt",
            "OBS:global=0.0pt/-7.0pt/0.0pt/2.5pt",
            "OBS:delta=0"
        ])
    }

    func testGlobaldefsAffectsNamedAndNumberedRegistersAlike() throws {
        try check(#"""
        \ExplSyntaxOn
        \def\Qout#1{\immediate\write16{OBS:#1=\the\l_tmpa_int/\the\count26/\the\l_tmpa_dim/\the\dimen17}}
        \begingroup
         \globaldefs=1\relax
         \l_tmpa_int=5\relax \count26=5\relax
         \l_tmpa_dim=2pt\relax \dimen17=2pt\relax
        \endgroup
        \Qout{positive}
        \begingroup
         \globaldefs=-1\relax
         \global\l_tmpa_int=7\relax \global\count26=7\relax
         \global\l_tmpa_dim=4pt\relax \global\dimen17=4pt\relax
         \Qout{inside}
        \endgroup
        \Qout{restored}
        \immediate\write16{OBS:aliases=\the\count25/\the\l_tmpb_int/\the\dimen16/\the\l_tmpb_dim}
        \ExplSyntaxOff
        \documentclass{probe}
        \begin{document}A\end{document}
        """#, [
            "OBS:positive=5/5/2.0pt/2.0pt",
            "OBS:inside=7/7/4.0pt/4.0pt",
            "OBS:restored=5/5/2.0pt/2.0pt",
            "OBS:aliases=5/5/2.0pt/2.0pt"
        ])
    }
}
