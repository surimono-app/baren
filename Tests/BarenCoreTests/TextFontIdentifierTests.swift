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
