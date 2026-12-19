import Foundation
import XCTest
@testable import BarenCore

final class ExplStringVariantTests: XCTestCase {
    // Expected messages were recorded with upLaTeX, LaTeX 2024-11-01 PL2
    // and l3kernel 2025-01-18. Neither TeX Live nor a Japanese class is
    // required to run the native regression.
    private func checkReference(_ name: String) throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-jlreq")
        let input = try String(contentsOf: folder.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let expected = try String(contentsOf: folder.appendingPathComponent(name + ".expected"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let main = #"\documentclass{baren}\begin{document}\input{probe.tex}X\end{document}"#
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": main, "probe.tex": input],
                                       engineProfile: .upTeX)
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("TEST-") }, expected)
    }

    func testStringCasesExpandOnceAndAppendOnlyTheSelectedContinuation() throws {
        let main = #"""
        \documentclass{baren}\begin{document}\ExplSyntaxOn
        \def\name{blue}\def\alias{\name}\def\bad{\UndefinedBranch}
        \def\trace#1{\edef\answer{#1}\typeout{PFX:[\answer]}}
        \trace{\str_case:nnTF{\name}{{blue}{\bad}{\name}{N}}{T}{\bad}}
        \trace{\str_case:nnT{red}{{red}{}}{T}}
        \trace{\str_case:on\name{{blue}{B}}}
        \trace{\str_case:nnTF{red}{{blue}{\bad}}{\bad}{F}}
        \trace{\str_case:onTF\name{{blue}{B}{blue}{\bad}}{T}{\bad}}
        \trace{\str_case:onTF\alias{{blue}{\bad}{\name}{N}}{T}{\bad}}
        \trace{\str_case:onTF\name{{blue}{}}{T}{\bad}}
        \trace{\str_case:onT{red}{{blue}{\bad}}{\bad}}
        \trace{\str_case:onF{red}{{blue}{\bad}}{F}}
        \trace{\str_case:onTF\c_sys_engine_str{{xetex}{}{luatex}{}}{\bad}{pdf}}
        \def\identity#1{#1}
        \trace{\str_case:onTF{\identity{two}}{{two}{2}}{T}{\bad}}
        \def\pick#1{(#1)}
        \trace{\str_case:nnTF{red}{{red}{\pick}}{{Y}}{\bad}}
        \let\saved\str_case:onTF\def\str_case:onTF{other}
        \trace{\saved\name{{blue}{B}}{T}{\bad}}
        \ExplSyntaxOff X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": main], engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["NT", "T", "B", "F", "BT", "NT", "T", "", "F", "pdf", "2T", "(Y)", "BT"].map { "PFX:[\($0)]" })
        }
    }

    func testStringUseReadsTheCurrentValueByTokenOrByExpandedName() throws {
        let main = #"""
        \documentclass{baren}\begin{document}\ExplSyntaxOn
        \def\prefix{style}\str_set:Nn\stylevar{solid}
        \ifx\str_use:N\tl_use:N\typeout{PFX:alias}\fi
        \def\first#1#2\stop{\ifx#1\tl_if_exist:NTF\typeout{PFX:checked}\fi}
        \expandafter\first\tl_use:N\stylevar\stop
        \edef\old{\str_use:c{\prefix var}}
        {\str_set:Nn\stylevar{regular}\typeout{PFX:\str_use:N\stylevar/\tl_use:c{stylevar}}}
        \typeout{PFX:\old/\str_use:N\stylevar}
        \let\saved\str_use:N\def\str_use:N#1{changed}
        \typeout{PFX:\saved\stylevar/\str_use:N\stylevar/\tl_use:N\stylevar}
        \typeout{PFX:\str_use:c{stylevar}}
        \tl_set:Nn\stylevar{}\typeout{PFX:[\saved\stylevar]}
        \ExplSyntaxOff X\end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": main], engineProfile: profile)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:alias", "PFX:checked", "PFX:regular/regular", "PFX:solid/solid",
                            "PFX:solid/changed/solid", "PFX:changed", "PFX:[]"])
        }
    }

    func testUnavailableVariablesDoNotTurnIntoAnEmptyString() throws {
        for call in [#"\str_use:N\missing"#, #"\str_use:c{missing}"#, #"\tl_use:c{missing}"#, #"\tl_use:N\relax"#] {
            let source = #"\documentclass{baren}\begin{document}\ExplSyntaxOn\edef\out{"# + call +
                #"}\ExplSyntaxOff X\end{document}"#
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                                       engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains("Undefined expl3 variable"), String(describing: error))
                }
            }
        }
    }

    func testStringsGeneratedVariantsAndPropertyTokensMatchUpLaTeX() throws {
        try checkReference("operations")
    }

    func testNestedConditionsDuringDimensionIntegerAndCaseLookaheadMatchTeX() throws {
        try checkReference("conditionals")
    }

    func testPropertyAndSequenceCollectionsMatchUpLaTeX() throws {
        try checkReference("collections")
    }

    func testPageStyleAndConditionalConstructionMatchUpLaTeX() throws {
        try checkReference("page-style")
    }

    func testUnsupportedConversionCannotReuseAnExistingAdapter() {
        let source = #"\ExplSyntaxOn\cs_new:Nn\sample:NN{}\cs_generate_variant:Nn\sample:NN{VN}\ExplSyntaxOff"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported expl3 variant"))
        }
    }

    func testDualMathAlphabetKeepsBothFamiliesSelectedInsideItsArgument() throws {
        let source = #"""
        \documentclass{baren}
        \DeclareSymbolFont{mymincho}{JY2}{mc}{m}{n}
        \DeclareSymbolFontAlphabet{\SpecialLatin}{operators}
        \DeclareSymbolFontAlphabet{\SpecialJP}{mymincho}
        \reDeclareMathAlphabet{\Together}{\SpecialLatin}{\SpecialJP}
        \begin{document}
        $\Together{\typeout{TEST-alphabet=\ifnum\fam=\symoperators L\else?\fi/\ifnum\jfam=\symmymincho J\else?\fi}X}$
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], engineProfile: .upTeX)
        XCTAssertEqual(doc.messages, ["TEST-alphabet=L/J"])
    }
}
