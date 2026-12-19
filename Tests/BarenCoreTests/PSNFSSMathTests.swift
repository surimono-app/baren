import XCTest
@testable import BarenCore

final class PSNFSSMathTests: XCTestCase {
    private func files(_ body: String) -> [String: String] {
        let source = #"""
        \documentclass{probe}
        \DeclareSymbolFont{operators}{OT1}{ztmcm}{m}{n}
        \DeclareSymbolFont{letters}{OML}{ztmcm}{m}{it}
        \DeclareSymbolFont{symbols}{OMS}{ztmcm}{m}{n}
        \DeclareSymbolFont{largesymbols}{OMX}{ztmcm}{m}{n}
        \DeclareMathSizes{10}{10}{7.4}{6}
        \thinmuskip=2mu \medmuskip=2.5mu plus 1mu minus 1mu \thickmuskip=4mu plus 1.5mu minus 1mu
        \pagestyle{empty}\begin{document}
        \#(body)
        \end{document}
        """#
        return [
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#,
            "main.tex": source,
            "ot1ztmcm.fd": #"\DeclareFontFamily{OT1}{ztmcm}{}\DeclareFontShape{OT1}{ztmcm}{m}{n}{<->zptmcm7t}{}"#,
            "omlztmcm.fd": #"\DeclareFontFamily{OML}{ztmcm}{\skewchar\font=127}\DeclareFontShape{OML}{ztmcm}{m}{it}{<->zptmcm7m}{}"#,
            "omsztmcm.fd": #"\DeclareFontFamily{OMS}{ztmcm}{\skewchar\font=48}\DeclareFontShape{OMS}{ztmcm}{m}{n}{<->zptmcm7y}{}"#,
            "omxztmcm.fd": #"\DeclareFontFamily{OMX}{ztmcm}{}\DeclareFontShape{OMX}{ztmcm}{m}{n}{<->zptmcm7v}{}"#
        ]
    }

    func testFourFamiliesAtDeclaredScalesAndReferenceFormulaDimensions() throws {
        // Original LaTeX values from Tests/Fixtures/mathptmx-reference.
        let input = files(#"""
        \def\showfamily#1{\typeout{F#1=\fontname\textfont#1/\fontname\scriptfont#1/\fontname\scriptscriptfont#1}}
        \def\checkformula#1{\setbox0=\hbox{$#1$}\typeout{BOX=\number\wd0,\number\ht0,\number\dp0}\copy0\par}
        \checkformula{1+2=3}
        \showfamily0\showfamily1\showfamily2\showfamily3
        \typeout{SKEW=\the\skewchar\scriptfont1/\the\skewchar\textfont2}
        \checkformula{\Gamma+\alpha\leq\Omega}
        \checkformula{A_{x^2}+B}
        \checkformula{\displaystyle\sqrt{\frac{x+1}{y}}+\sum_{i=1}^{2} x_i}
        \checkformula{\hat u+\bar v}
        """#)
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: profile)
            for (family, name) in ["zptmcm7t", "zptmcm7m", "zptmcm7y", "zptmcm7v"].enumerated() {
                XCTAssertTrue(doc.messages.contains("F\(family)=\(name)/\(name) at 7.4pt/\(name) at 6.0pt"))
            }
            XCTAssertTrue(doc.messages.contains("SKEW=127/48"))
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX=") }, [
                "BOX=2474760,438432,53408", "BOX=2858126,447603,86504", "BOX=1971011,440395,183099",
                "BOX=4101243,1218785,772183", "BOX=1309904,438432,53408"
            ])
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(Set(page.runs.compactMap(\.texFont)), Set(PSNFSSMath.allCases.map(\.rawValue)))
            XCTAssertEqual(page.runs.count, 33)
            XCTAssertFalse(try doc.classicDVI().isEmpty)
            XCTAssertThrowsError(try Baren.html(doc)) { error in
                XCTAssertTrue(String(describing: error).contains("PSNFSS math display"))
            }
        }
    }

    func testActualFontDefinitionRequiredEvenForUnusedStyles() throws {
        for replacement in [nil, "zptmcm7t", "cmmi10", "other"] as [String?] {
            var input = files("$1$")
            input["omlztmcm.fd"] = replacement.map { name in
                #"\DeclareFontFamily{OML}{ztmcm}{}\DeclareFontShape{OML}{ztmcm}{m}{it}{<->\#(name)}{}"#
            }
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains(replacement == nil ? "omlztmcm.fd" : "PSNFSS math font mapping"), String(describing: $0))
            }
        }
    }

    func testRawMathCommandsReachMissingPacketChecksEvenWithDisplaySuccessor() throws {
        for (symbol, slot) in [(#"$\amalg$"#, 113), (#"$\jmath$"#, 124),
                               (#"$\coprod$"#, 96), (#"$\displaystyle\coprod$"#, 97)] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files(symbol),
                                                   fontProfile: .computerModern, engineProfile: .dvi)) { error in
                XCTAssertTrue(String(describing: error).contains("Unavailable PSNFSS math glyph"), String(describing: error))
                let first = String(describing: error).split(separator: "\n").first
                XCTAssertTrue(first?.hasSuffix("slot \(slot)") == true, String(describing: error))
            }
        }
    }

    func testTimesAlphabetSubstitutionAndScriptScales() throws {
        var input = files(#"""
        \setbox0=\hbox{$1$}
        \typeout{ALPHA=\fontname\textfont4/\fontname\scriptfont5}
        $\mathchar"0441+\mathchar"0578$
        """#)
        input["main.tex"] = input["main.tex"]?.replacingOccurrences(of: #"\pagestyle"#, with: #"""
        \DeclareSymbolFont{bold}{OT1}{ptm}{bx}{n}
        \DeclareSymbolFont{italic}{OT1}{ptm}{m}{it}
        \pagestyle
        """#)
        input["ot1ptm.fd"] = #"""
        \DeclareFontFamily{OT1}{ptm}{}
        \DeclareFontShape{OT1}{ptm}{bx}{n}{<->ssub*ptm/b/n}{}
        \DeclareFontShape{OT1}{ptm}{b}{n}{<->ptmb7t}{}
        \DeclareFontShape{OT1}{ptm}{m}{it}{<->ptmri7t}{}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertTrue(doc.messages.contains("ALPHA=ptmb7t/ptmri7t at 7.4pt"))
        XCTAssertEqual(doc.pages.first?.runs.compactMap(\.texFont), ["ptmb7t", "zptmcm7t", "ptmri7t"])
        let declaration = try XCTUnwrap(input["main.tex"])
        for slot in [#"0400"#, #"0500"#] {
            input["main.tex"] = declaration.replacingOccurrences(
                of: #"\mathchar"0441+\mathchar"0578"#, with: #"\mathchar"\#(slot)"#)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS Times math alphabet glyph"), String(describing: $0))
            }
        }
        input["main.tex"] = declaration.replacingOccurrences(of: #"\pagestyle"#, with: #"""
        \DeclareMathAlphabet{\mathbf}{OT1}{ptm}{bx}{n}
        \DeclareMathAlphabet{\mathit}{OT1}{ptm}{m}{it}
        \pagestyle
        """#).replacingOccurrences(of: #"\mathchar"0441+\mathchar"0578"#, with: #"\mathbf{A}+\mathit{x}"#)
        let actual = try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(actual.pages.first?.runs.compactMap(\.texFont), ["ptmb7t", "zptmcm7t", "ptmri7t"])
        input["main.tex"] = declaration
        input["ot1ptm.fd"] = input["ot1ptm.fd"]?.replacingOccurrences(of: "ptmri7t", with: "ptmr7t")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math alphabet"), String(describing: $0))
        }
    }

    func testOrdinarySymbolAndLetterSlotsCannotBorrowTextAlphabetMetrics() throws {
        for shape in [#"{OML}{cmm}{m}{it}{<->ptmb7t}"#, #"{OMS}{cmsy}{m}{n}{<->ptmri7t}"#] {
            let main = #"""
            \documentclass{probe}\pagestyle{empty}
            \DeclareFontShape\#(shape){}
            \begin{document}$x+1$\end{document}
            """#
            let input = ["main.tex": main, "probe.cls": try XCTUnwrap(files("")["probe.cls"])]
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .pdfTeX))
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input,
                                                   fontProfile: .computerModern, engineProfile: .dvi)) {
                XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math alphabet"), String(describing: $0))
            }
        }
    }

    func testIncompleteFamilySetCannotFallBackEvenIfDefinitionIsPresent() throws {
        var input = files("$1$")
        input["main.tex"] = input["main.tex"]?.replacingOccurrences(of: #"\DeclareSymbolFont{letters}{OML}{ztmcm}{m}{it}"#, with: "")
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: input, fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family 0"), String(describing: $0))
        }
    }

    func testWarningPacketsNeverBecomeInventedMathGlyphs() throws {
        for (role, slots) in [(PSNFSSMath.operators, [17, 32]), (.letters, [124]), (.symbols, [113]), (.largeSymbols, [96, 97])] {
            let font = MathFont(name: role.rawValue, metrics: try role.metrics(), size: 655360)
            for slot in slots {
                XCTAssertThrowsError(try font.glyph(UInt8(slot), text: "X")) {
                    XCTAssertTrue(String(describing: $0).contains("Unavailable PSNFSS math glyph"))
                }
            }
        }
    }
}
