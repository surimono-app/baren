import XCTest
@testable import BarenCore

final class TextFontIdentifierTests: XCTestCase {
    private func run(_ body: String, preamble: String = "") throws -> CompilationOutput {
        let source = #"\documentclass{probe}\pagestyle{empty}"# + preamble
            + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern)
    }

    func testCurrentFontPrecedesPendingRequestAndSurvivesAnInnerGroup() throws {
        let trace = #"\typeout{ID=\expandafter\string\the\font/\fontname\font}"#
        let result = try run(#"""
        \let\cur\font
        \edef\keep{\the\cur}
        {\fontsize{9}{11}\showid\selectfont\showid
         \expandafter\let\expandafter\saved\the\font
         \expandafter\ifx\the\font\saved\typeout{equal}\fi
         A{\keep B}C}
        \showid D
        {\fontsize{11}{12}\selectfont\showid}
        {\bfseries\showid}{\itshape\showid}
        {\nullfont\expandafter\ifx\the\font\nullfont\typeout{null}\fi}
        """#, preamble: #"\def\showid{"# + trace + #"}\showid"#)
        XCTAssertEqual(result.document.messages, [
            #"ID=\OT1/cmr/m/n/10/cmr10"#, #"ID=\OT1/cmr/m/n/10/cmr10"#,
            #"ID=\OT1/cmr/m/n/9/cmr9"#, "equal", #"ID=\OT1/cmr/m/n/10/cmr10"#,
            #"ID=\OT1/cmr/m/n/10.95/cmr10 at 10.95pt"#,
            #"ID=\OT1/cmr/bx/n/10/cmbx10"#, #"ID=\OT1/cmr/m/it/10/cmti10"#, "null"
        ])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmr9", "cmr10", "cmr9", "cmr10"])
    }

    func testReusingAnInstanceChangesSpellingButDoesNotReplaceSavedTokens() throws {
        let result = try run(#"""
        \edef\saved{\the\font}
        {\font\foo=cmr10 \edef\later{\the\font}
         \ifx\saved\later\typeout{same}\fi
         \typeout{TOK=\expandafter\string\saved/\meaning\saved}
         \font\foo=cmr12 \let\bar\foo
         \typeout{LET=\expandafter\string\the\bar/\fontname\bar}
         \foo A\saved B{\fontsize{12}{15}\selectfont
           \typeout{NFSS=\expandafter\string\the\foo}}}
        \typeout{OUT=\expandafter\string\saved/\expandafter\fontname\saved}
        \font\!=cmr10 \typeout{ONE=\meaning\saved}
        \font~=cmr10 \typeout{ACTIVE=\meaning\saved}
        """#)
        XCTAssertEqual(result.document.messages, [
            "same", #"TOK=\foo/macro:->\foo "#, #"LET=\foo/cmr12"#,
            #"NFSS=\OT1/cmr/m/n/12"#, #"OUT=\foo/cmr10"#,
            #"ONE=macro:->\! "#, #"ACTIVE=macro:->\FONT~ "#
        ])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont), ["cmr12", "cmr10"])
    }

    func testPhysicalIdentityIsSharedByMathTextAndExplicitAliases() throws {
        let result = try run(#"""
        \font\abc=cmr10 \abc $x$
        \typeout{IDS=\expandafter\string\the\font/\expandafter\string\the\textfont0}
        \font\xyz=cmr10 \edef\op{\the\textfont0}\edef\cur{\the\font}
        \typeout{IDS=\expandafter\string\op/\expandafter\string\cur}
        \ifx\op\cur\typeout{same}\fi
        \font\other=cmr10 at 12pt \edef\larger{\the\other}
        \ifx\cur\larger\bad\fi
        \def\xyz{X}\op A\larger B
        """#)
        XCTAssertEqual(result.document.messages, [#"IDS=\abc/\abc"#, #"IDS=\xyz/\xyz"#, "same"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "xAB")
    }

    func testAnIndependentAlphabetNamesTheFontOnFirstUseAndAtLaterSizes() throws {
        let result = try run(#"""
        \font\b=cmbx10 \font\s=cmbx7 \font\t=cmbx5
        $x$\typeout{A=\expandafter\string\the\b}
        $\mathbf{x\typeout{B=\expandafter\string\the\b}}$
        \typeout{C=\expandafter\string\the\s/\expandafter\string\the\t}
        \font\another=cmbx10 $\mathbf{y}$
        {\bfseries\typeout{D=\expandafter\string\the\font}}
        \font\largeface=cmbx12 {\fontsize{12}{14}\selectfont $x$}
        \typeout{E=\expandafter\string\the\largeface/\expandafter\string\the\textfont4}
        $x$\typeout{F=\expandafter\string\the\textfont4}
        """#)
        XCTAssertEqual(result.document.messages, [
            #"A=\b"#, #"B=\OT1/cmr/bx/n/10"#, #"C=\OT1/cmr/bx/n/7/\OT1/cmr/bx/n/5"#,
            #"D=\another"#, #"E=\OT1/cmr/bx/n/12/\OT1/cmr/bx/n/12"#, #"F=\another"#
        ])
    }

    func testDifferentAlphabetsUseTheirOwnPhysicalNames() throws {
        let result = try run(#"""
        \font\fooa=cmti10 \font\foob=cmbx10 \font\fooc=cmss10
        $\mathit{x}\mathbf{y}\mathsf{z}$
        \typeout{F=\expandafter\string\the\fooa/\expandafter\string\the\foob/\expandafter\string\the\fooc}
        """#)
        XCTAssertEqual(result.document.messages,
                       [#"F=\OT1/cmr/m/it/10/\OT1/cmr/bx/n/10/\OT1/cmss/m/n/10"#])
    }

    func testMathSetupNamesThePhysicalFontBeforeHooksEvenWithoutARegisterQuery() throws {
        let hook = #"\makeatletter\every@math@size{\typeout{HOOK=\expandafter\string\the\scriptfont0}}"#
        let trace = #"""
        \typeout{A=\expandafter\string\the\scriptfont0}
        {\fontsize{7}{8}\selectfont\typeout{B=\expandafter\string\the\font}}
        """#
        let expected = #"HOOK=\OT1/cmr/m/n/7"#
        let before = try run(#"\font\s=cmr7 \edef\keep{\the\s}$x$\typeout{S=\expandafter\string\keep}"# + trace,
                             preamble: hook)
        XCTAssertEqual(before.document.messages, [
            expected, #"S=\OT1/cmr/m/n/7"#, #"A=\OT1/cmr/m/n/7"#, #"B=\OT1/cmr/m/n/7"#
        ])
        let after = try run(#"$x$\font\s=cmr7 "# + trace)
        XCTAssertEqual(after.document.messages, [#"A=\s"#, #"B=\s"#])
        let both = try run(#"\font\s=cmr7 $x$\font\q=cmr7 "# + trace)
        XCTAssertEqual(both.document.messages, [#"A=\q"#, #"B=\q"#])
    }

    func testDistinctMathSizesSharingOneTFMAndInspectionOnly() throws {
        let result = try run(#"""
        $x$
        \def\ids#1{\typeout{F#1=\expandafter\string\the\textfont#1/%
            \expandafter\string\the\scriptfont#1/\expandafter\string\the\scriptscriptfont#1}}
        \ids1\ids2\ids3
        \typeout{FONT=\expandafter\fontname\the\scriptfont1}
        """#)
        XCTAssertEqual(result.document.messages, [
            #"F1=\OML/cmm/m/it/10/\OML/cmm/m/it/7/\OML/cmm/m/it/5"#,
            #"F2=\OMS/cmsy/m/n/10/\OMS/cmsy/m/n/7/\OMS/cmsy/m/n/5"#,
            #"F3=\OMX/cmex/m/n/5/\OMX/cmex/m/n/5/\OMX/cmex/m/n/5"#,
            "FONT=cmmi7"
        ])
        XCTAssertThrowsError(try run(#"$x$\the\textfont1 X"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable physical text font"))
        }
    }

    func testRequestedNameAndPhysicalIdentifierCanDiffer() throws {
        let result = try run(#"""
        \makeatletter
        \def\observe{\typeout{ID=\expandafter\string\the\font/\meaning\font@name}}
        {\fontsize{11}{12}\selectfont\observe}
        {\itshape\observe}
        {\slshape\observe}
        {\sffamily\observe}
        \observe A
        """#)
        XCTAssertEqual(result.document.messages, [
            #"ID=\OT1/cmr/m/n/10.95/macro:->\OT1/cmr/m/n/11 "#,
            #"ID=\OT1/cmr/m/it/10/macro:->\OT1/cmr/m/it/10 "#,
            #"ID=\OT1/cmr/m/sl/10/macro:->\OT1/cmr/m/sl/10 "#,
            #"ID=\OT1/cmss/m/n/10/macro:->\OT1/cmss/m/n/10 "#,
            #"ID=\OT1/cmr/m/n/10/macro:->\OT1/cmss/m/n/10 "#
        ])
    }

    func testIdentityCannotBeAssignedAndUnknownFacesCannotBeInferred() {
        XCTAssertThrowsError(try run(#"\expandafter\def\the\font{X}Y"#))
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex",
            files: ["main.tex": #"\edef\x{\the\font}"#]))
    }
}
