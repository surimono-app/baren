import XCTest
@testable import BarenCore

final class ExplVariantProtectionTests: XCTestCase {
    private func check(_ code: String, _ expected: [String], fonts: BarenFontProfile = .bundled,
                       profiles: [BarenEngineProfile] = [.standard, .pdfTeX, .dvi, .pTeX, .upTeX]) throws {
        let source = #"\documentclass{probe}\ExplSyntaxOn"# + "\n" + code + "\n"
            + #"\ExplSyntaxOff\begin{document}X\end{document}"#
        for profile in profiles {
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                                  fontProfile: fonts, engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("VAR:") }, expected, profile.rawValue)
        }
    }

    func testRegeneratedVariantOfDefinitionPrimitiveIsProtectedAndLong() throws {
        try check(#"""
        \cs_undefine:N\cs_set_nopar:cpe
        \cs_generate_variant:Nn\cs_set_nopar:Npe{c}
        \protected\long\def\reference{\exp_args:Nc\cs_set_nopar:Npe}
        \typeout{VAR:match=\ifx\reference\cs_set_nopar:cpe Y\else N\fi}
        \edef\saved{\cs_set_nopar:cpe}
        \saved{sample:n}#1{X#1}
        \typeout{VAR:result=\sample:n{7}}
        """#, ["VAR:match=Y", "VAR:result=X7"])
    }

    func testProtectionIsChosenAtDeclarationButTheBaseIsReadAtUse() throws {
        try check(#"""
        \let\sample_set:N\edef
        \let\sample_print:N\string
        \cs_generate_variant:Nn\sample_set:N{c}
        \cs_generate_variant:Nn\sample_print:N{c}
        \edef\held{\sample_set:c}
        \edef\result{\sample_print:c{sample}}
        \typeout{VAR:expanded=\result}
        \let\sample_set:N\def
        \def\marker{A}
        \held{example}{\marker}
        \def\marker{B}
        \typeout{VAR:late=\example}
        """#, [#"VAR:expanded=\sample"#, "VAR:late=B"])
    }

    func testProtectedAndExpandableMacroBasesAndForwardDeclarations() throws {
        try check(#"""
        \protected\def\sample_protected:N#1{P}
        \long\def\sample_expand:N#1{E}
        \cs_generate_variant:Nn\sample_protected:N{c}
        \cs_generate_variant:Nn\sample_expand:N{c}
        \cs_generate_variant:Nn\sample_future:N{c}
        \protected\long\def\reference{\exp_args:Nc\sample_protected:N}
        \typeout{VAR:protected=\ifx\reference\sample_protected:c Y\else N\fi}
        \long\def\reference{\exp_args:Nc\sample_future:N}
        \typeout{VAR:forward=\ifx\reference\sample_future:c Y\else N\fi}
        \def\sample_future:N#1{F}
        \typeout{VAR:later=\sample_expand:c{sample}\sample_future:c{sample}}
        """#, ["VAR:protected=Y", "VAR:forward=Y", "VAR:later=EF"])
    }

    func testRegisterCharacterAndPrimitiveBasesWithNamedAdapters() throws {
        try check(#"""
        \countdef\sample_reg:N=219\relax
        \let\sample_char:N?
        \chardef\sample_const:N=53\relax
        \cs_generate_variant:Nn\sample_reg:N{c}
        \cs_generate_variant:Nn\sample_char:N{c}
        \cs_generate_variant:Nn\sample_const:N{c}
        \let\sample_write:n\message
        \let\sample_text:n\detokenize
        \cs_generate_variant:cn{sample_write:n}{e}
        \cs_generate_variant:cn{sample_text:n}{e,x}
        \edef\held{\sample_reg:c\sample_char:c\sample_const:c\sample_write:e\sample_text:x}
        \def\reference{\sample_reg:c\sample_char:c\sample_const:c\sample_write:e\sample_text:x}
        \typeout{VAR:held=\ifx\reference\held Y\else N\fi}
        \long\def\reference{\exp_args:Ne\sample_text:n}
        \typeout{VAR:expands=\ifx\reference\sample_text:e Y\else N\fi}
        """#, ["VAR:held=Y", "VAR:expands=Y"])
    }

    func testImplicitRelaxAndRegisterAndFontMeanings() throws {
        try check(#"""
        \cs_generate_variant:cn{Qmissing:N}{c}
        \protected\long\def\Qtest{\exp_args:Nc\Qmissing:N}
        \immediate\write16{VAR:forward=\ifx\Qtest\Qmissing:c P\else N\fi}
        \immediate\write16{VAR:base=\ifx\relax\Qmissing:N R\else N\fi}
        \toksdef\Qta:N=224 \dimendef\Qtb:N=224 \skipdef\Qtc:N=224 \muskipdef\Qtd:N=224
        \let\Qfont:N\nullfont
        \cs_generate_variant:Nn\Qta:N{c}
        \cs_generate_variant:Nn\Qtb:N{c}
        \cs_generate_variant:Nn\Qtc:N{c}
        \cs_generate_variant:Nn\Qtd:N{c}
        \cs_generate_variant:Nn\Qfont:N{c}
        \edef\Qresult{\Qta:c\Qtb:c\Qtc:c\Qtd:c\Qfont:c}
        \def\Qtest{\Qta:c\Qtb:c\Qtc:c\Qtd:c\Qfont:c}
        \immediate\write16{VAR:held=\ifx\Qtest\Qresult Y\else N\fi}
        """#, ["VAR:forward=P", "VAR:base=R", "VAR:held=Y"])
    }

    func testRepeatedDeclarationsAndConditionalBase() throws {
        try check(#"""
        \let\Qout:n\message
        \cs_generate_variant:Nn\Qout:n{V,v,e,f,o}
        \let\Qout:n\detokenize
        \cs_generate_variant:Nn\Qout:n{V,v,e,f,o}
        \edef\Qheld{\Qout:V\Qout:v\Qout:e\Qout:f\Qout:o}
        \def\Qtest{\Qout:V\Qout:v\Qout:e\Qout:f\Qout:o}
        \immediate\write16{VAR:protected=\ifx\Qtest\Qheld Y\else N\fi}
        \let\Qcond:N\ifnum
        \cs_generate_variant:Nn\Qcond:N{c}
        \long\def\Qtest{\exp_args:Nc\Qcond:N}
        \immediate\write16{VAR:if=\ifx\Qtest\Qcond:c Y\else N\fi}
        """#, ["VAR:protected=Y", "VAR:if=Y"])
    }

    func testSavedPrimitiveAfterOriginalIsReplaced() throws {
        try check(#"""
        \let\Qdefine:N\edef
        \let\Qcheck:N\ifnum
        \begingroup
         \let\edef\relax
         \let\ifnum\relax
         \cs_generate_variant:Nn\Qdefine:N{c}
         \cs_generate_variant:Nn\Qcheck:N{c}
        \endgroup
        \protected\long\def\Qreference{\exp_args:Nc\Qdefine:N}
        \immediate\write16{VAR:assign=\ifx\Qreference\Qdefine:c P\else E\fi}
        \long\def\Qreference{\exp_args:Nc\Qcheck:N}
        \immediate\write16{VAR:condition=\ifx\Qreference\Qcheck:c E\else P\fi}
        """#, ["VAR:assign=P", "VAR:condition=E"])
    }

    func testProtectionFromPrintedPrimitiveMeaning() throws {
        try check(#"""
        \let\Qfirst:N\ifpdfprimitive
        \let\Qsecond:N\romannumeral
        \let\Qthird:N\romannumeral
        \cs_generate_variant:Nn\Qfirst:N{c}
        \cs_generate_variant:Nn\Qsecond:N{c}
        \begingroup
         \escapechar=112\relax
         \cs_generate_variant:Nn\Qthird:N{c}
        \endgroup
        \protected\long\def\Qreference{\exp_args:Nc\Qfirst:N}
        \immediate\write16{VAR:ifpdfprimitive=\ifx\Qreference\Qfirst:c P\else E\fi}
        \protected\long\def\Qreference{\exp_args:Nc\Qsecond:N}
        \immediate\write16{VAR:roman=\ifx\Qreference\Qsecond:c P\else E\fi}
        \protected\long\def\Qreference{\exp_args:Nc\Qthird:N}
        \immediate\write16{VAR:escape=\ifx\Qreference\Qthird:c P\else E\fi}
        """#, ["VAR:ifpdfprimitive=P", "VAR:roman=E", "VAR:escape=P"])
    }

    func testLaTeXCommandsKeepTheirExpandableVariants() throws {
        try check(#"""
        \let\Qhook:n\UseHook
        \let\Qdecimal:N\__fp_to_decimal:w
        \let\Qdeclare:n\newcommand
        \let\Qfinish:n\end
        \let\Qunderline:n\underline
        \cs_generate_variant:Nn\Qhook:n{e}
        \cs_generate_variant:Nn\Qdecimal:N{c}
        \cs_generate_variant:Nn\Qdeclare:n{e}
        \cs_generate_variant:Nn\Qfinish:n{e}
        \cs_generate_variant:Nn\Qunderline:n{e}
        \long\def\Qtest{\exp_args:Ne\Qhook:n}
        \immediate\write16{VAR:hook=\ifx\Qtest\Qhook:e Y\else N\fi}
        \long\def\Qtest{\exp_args:Nc\Qdecimal:N}
        \immediate\write16{VAR:number=\ifx\Qtest\Qdecimal:c Y\else N\fi}
        \long\def\Qtest{\exp_args:Ne\Qdeclare:n}
        \immediate\write16{VAR:command=\ifx\Qtest\Qdeclare:e Y\else N\fi}
        \long\def\Qtest{\exp_args:Ne\Qfinish:n}
        \immediate\write16{VAR:end=\ifx\Qtest\Qfinish:e Y\else N\fi}
        \long\def\Qtest{\exp_args:Ne\Qunderline:n}
        \immediate\write16{VAR:underline=\ifx\Qtest\Qunderline:e Y\else N\fi}
        """#, ["VAR:hook=Y", "VAR:number=Y", "VAR:command=Y", "VAR:end=Y", "VAR:underline=Y"])
    }

    func testMarginKernsExpandInDefinitions() throws {
        try check(#"""
        \let\Qleft\leftmarginkern
        \let\Qright\rightmarginkern
        \immediate\write16{VAR:left=\expandafter\ifx\noexpand\Qleft\Qleft S\else D\fi}
        \immediate\write16{VAR:right=\expandafter\ifx\noexpand\Qright\Qright S\else D\fi}
        \let\Qleft:N\leftmarginkern
        \let\Qright:N\rightmarginkern
        \setbox5=\hbox{A}\chardef\Qbox=5\relax
        \cs_generate_variant:Nn\Qleft:N{c}
        \cs_generate_variant:Nn\Qright:N{c}
        \edef\Qresult{\Qleft:c{Qbox}/\Qright:c{Qbox}}
        \immediate\write16{VAR:edge=\meaning\Qresult}
        """#, ["VAR:left=D", "VAR:right=D", "VAR:edge=macro:->0pt/0pt"],
            fonts: .computerModern, profiles: [.standard, .pdfTeX, .dvi])
    }

    func testJapaneseNumeralAndAssignableDigit() throws {
        try check(#"""
        \let\Qnumber:N\kansuji
        \let\Qregister:N\kansujichar
        \cs_generate_variant:Nn\Qnumber:N{c}
        \cs_generate_variant:Nn\Qregister:N{c}
        \long\def\Qtest{\exp_args:Nc\Qnumber:N}
        \immediate\write16{VAR:kansuji=\ifx\Qtest\Qnumber:c Y\else N\fi}
        \protected\long\def\Qtest{\exp_args:Nc\Qregister:N}
        \immediate\write16{VAR:kansujichar=\ifx\Qtest\Qregister:c Y\else N\fi}
        """#, ["VAR:kansuji=Y", "VAR:kansujichar=Y"], profiles: [.pTeX, .upTeX])
    }

    func testSavedEndImplicitBracesAndOtherUnexpandableCommands() throws {
        try check(#"""
        \makeatletter
        \def\Qcheck#1#2{
          \let\Qbase:N#1
          \cs_undefine:N\Qbase:c
          \cs_generate_variant:Nn\Qbase:N{c}
          \protected\long\def\Qreference{\exp_args:Nc\Qbase:N}
          \immediate\write16{VAR:#2=\ifx\Qreference\Qbase:c P\else E\fi}}
        \Qcheck\vcenter{vcenter}
        \Qcheck\batchmode{batchmode}
        \Qcheck\nonstopmode{nonstopmode}
        \Qcheck\scrollmode{scrollmode}
        \Qcheck\errorstopmode{errorstopmode}
        \Qcheck\interactionmode{interactionmode}
        \Qcheck\@@end{@@end}
        \Qcheck\bgroup{bgroup}
        \Qcheck\egroup{egroup}
        \Qcheck\shipout{shipout}
        \makeatother
        """#, [
            "VAR:vcenter=P", "VAR:batchmode=P", "VAR:nonstopmode=P",
            "VAR:scrollmode=P", "VAR:errorstopmode=P", "VAR:interactionmode=P",
            "VAR:@@end=P", "VAR:bgroup=P", "VAR:egroup=P",
            "VAR:shipout=P"
        ])
    }

    func testControlSymbolsAndNamedRegisters() throws {
        try check(##"""
        \makeatletter
        \long\def\Qtest#1#2{
         \ifdefined#1
          \let\Qsaved:N#1
          \cs_undefine:N\Qsaved:c
          \cs_generate_variant:Nn\Qsaved:N{c}
          \protected\long\def\Qref{\exp_args:Nc\Qsaved:N}
          \long\def\Qplain{\exp_args:Nc\Qsaved:N}
          \immediate\write16{VAR:#2=\ifx\Qref\Qsaved:c P\else\ifx\Qplain\Qsaved:c E\else?\fi\fi}
         \else
          \immediate\write16{VAR:#2=-}
         \fi}
        \Qtest\-{hyphen}
        \Qtest\/{italic}
        \Qtest\ {space}
        \Qtest\%{percent}
        \Qtest\&{ampersand}
        \Qtest\#{hash}
        \Qtest\alpha{alpha}
        \Qtest\textwidth{width}
        \Qtest\z@{zero}
        \Qtest\baselineskip{baseline}
        \Qtest\par{par}
        \Qtest\input{input}
        \makeatother
        """##, [
            "VAR:hyphen=E", "VAR:italic=P", "VAR:space=P",
            "VAR:percent=P", "VAR:ampersand=P", "VAR:hash=P",
            "VAR:alpha=P", "VAR:width=P", "VAR:zero=P",
            "VAR:baseline=P", "VAR:par=P", "VAR:input=E"
        ])
    }

    func testEscapeRangeAndExistingProtectedVariant() throws {
        try check(#"""
        \def\Qtest#1{
         \cs_undefine:N\Qsaved:c
         \cs_generate_variant:Nn\Qsaved:N{c}
         \protected\long\def\Qref{\exp_args:Nc\Qsaved:N}
         \immediate\write16{VAR:#1=\ifx\Qref\Qsaved:c P\else E\fi}}
        \let\Qsaved:N\romannumeral
        \begingroup \escapechar=-1 \Qtest{minus}\endgroup
        \begingroup \escapechar=256 \Qtest{high}\endgroup
        \begingroup \escapechar=112 \Qtest{prefix}\endgroup
        \let\Qsaved:N\edef \Qtest{first}
        \let\Qsaved:N\string
        \cs_generate_variant:Nn\Qsaved:N{c}
        \protected\long\def\Qref{\exp_args:Nc\Qsaved:N}
        \immediate\write16{VAR:again=\ifx\Qref\Qsaved:c P\else E\fi}
        """#, [
            "VAR:minus=E", "VAR:high=E", "VAR:prefix=P",
            "VAR:first=P", "VAR:again=P"
        ])
    }

    func testConditionalVariantOfAnAssignment() throws {
        try check(#"""
        \let\Qprobe:NTF\edef
        \prg_generate_conditional_variant:Nnn\Qprobe:N{c}{TF}
        \protected\long\def\Qref{\exp_args:Nc\Qprobe:NTF}
        \immediate\write16{VAR:conditional=\ifx\Qref\Qprobe:cTF P\else E\fi}
        """#, [
            "VAR:conditional=P"
        ])
    }
}
