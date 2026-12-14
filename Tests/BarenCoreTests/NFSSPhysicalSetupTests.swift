import XCTest
@testable import BarenCore

final class NFSSPhysicalSetupTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + source], fontProfile: .computerModern)
    }

    func testSilentScaleChangesThePhysicalSizeAndKeepsTheNFSSRequest() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.875]cmss10}{}
        \DeclareFontShape{OT1}{cmss}{m}{sl}{<->s*[1]cmssi10}{}
        \DeclareFontShape{OT1}{cmss}{m}{it}{<->ssub*cmss/m/sl}{}
        \makeatletter
        \def\select#1#2{%
          \fontsize{#1}{14}\usefont{OT1}{cmss}{m}{#2}%
          \typeout{F-\f@size/\fontname\font/\number\fontdimen6\font}AB}
        \makeatother
        \begin{document}\noindent
        \select{11}{n} \select{13.5}{n} \select{10}{it} \select{11}{n}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, [
            "F-11/cmss10 at 9.625pt/630785", "F-13.5/cmss10 at 11.8125pt/774146",
            "F-10/cmssi10/655361", "F-11/cmss10 at 9.625pt/630785"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP), [
            630784, 630784, 774144, 774144, 655360, 655360, 630784, 630784
        ])
    }

    func testRomanScaleWithTrailingDecimalPointAndLongFraction() throws {
        let doc = try compile(#"""
        \DeclareFontShape{OT1}{cmr}{m}{sl}{<->s*[.9]cmr10}{}
        \DeclareFontShape{OT1}{cmr}{m}{it}{<->s*[1.]cmr10}{}
        \DeclareFontShape{OT1}{cmr}{m}{sc}{<->s*[1.123456789012345678901]cmr10}{}
        \makeatletter
        \def\select#1#2{\fontsize{#1}{14}\usefont{OT1}{cmr}{m}{#2}%
          \typeout{F-\f@size/\fontname\font/\number\fontdimen6\font}AB}
        \makeatother
        \begin{document}
        \noindent\select{11}{sl} \select{10}{it} \select{13.5}{sc} \select{11}{sl}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, [
            "F-11/cmr10 at 9.89993pt/648803", "F-10/cmr10/655361",
            "F-13.5/cmr10 at 15.16669pt/993966", "F-11/cmr10 at 9.89993pt/648803"
        ])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP),
                       [648802, 648802, 655360, 655360, 993964, 993964, 648802, 648802])
    }

    func testFolioAndMarkUseIndependentScales() throws {
        // A grouped folio selects the compact adapter. The stock
        // template runs as a box program, with the same requested size.
        for (folio, late) in [(#"\thepage"#, false), (#"{\thepage}"#, false), (#"{\thepage}"#, true)] {
            let style = #"\pagestyle{headings}"#
            let doc = try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.875]cmss10}{}
            \DeclareFontShape{OT1}{cmss}{m}{sl}{<->s*[.95]cmssi10}{}
            \renewcommand{\familydefault}{cmss}
            \makeatletter
            \def\ps@headings{\def\@oddhead{{\slshape\rightmark}\hfil\#(folio)}}
            \makeatother
            \#(late ? "" : style)
            \begin{document}
            \#(late ? style : "")
            \markright{XYZ}
            \noindent ABC
            \end{document}
            """#)
            let runs = doc.pages.flatMap(\.runs)
            let heads = runs.filter { $0.role == "header" }
            XCTAssertEqual(heads.map(\.text).joined(), "XYZ1")
            XCTAssertEqual(Set(heads.filter { $0.text != "1" }.map(\.sizeSP)), [622590])
            XCTAssertEqual(heads.first { $0.text == "1" }?.sizeSP, 573440)
            XCTAssertEqual(Set(runs.filter { $0.role == "body" }.map(\.sizeSP)), [573440])
        }
    }

    func testDifferentShapesCanUseTheSameTFMWithDifferentScales() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.75]cmss10}{}
        \DeclareFontShape{OT1}{cmss}{m}{sl}{<->*[1.125]cmss10}{}
        \def\pick#1{\usefont{OT1}{cmss}{m}{#1}\typeout{F-\fontname\font}AB}
        \begin{document}
        \noindent\pick{n}\pick{sl}\pick{n}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") },
                       ["F-cmss10 at 7.5pt", "F-cmss10 at 11.25pt", "F-cmss10 at 7.5pt"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.sizeSP),
                       [491520, 491520, 737280, 737280, 491520, 491520])
    }

    func testFamilyProgramRunsAfterSelectingEachNewPhysicalSelector() throws {
        let doc = try compile(#"""
        \def\spacing{\fontdimen2\font=.25em
          \fontdimen3\font=.2em \fontdimen4\font=.1em \fontdimen7\font=.125em}
        \DeclareFontFamily{OT1}{cmss}{\spacing}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
        \DeclareFontShape{OT1}{cmss}{m}{sl}{<->ssub*cmss/m/n}{}
        \def\select#1#2{\fontsize{#1}{17}\usefont{OT1}{cmss}{m}{#2}%
         \typeout{P-\fontname\font/\number\fontdimen2\font/\number\fontdimen3\font/\number\fontdimen4\font/\number\fontdimen7\font}A B}
        \begin{document}
        \noindent{\select{10}{n}\fontdimen2\font=6pt}\select{12}{n}\select{10}{sl}\select{10}{n}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("P-") }, [
            "P-cmss10/163840/131070/65540/81920",
            "P-cmss10 at 12.0pt/196608/157284/78648/98304",
            "P-cmss10/163840/131070/65540/81920",
            "P-cmss10/163840/131070/65540/81920"
        ])
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.count, 8)
        guard runs.count == 8 else { return }
        let widths = stride(from: 0, to: 8, by: 2).map { index in
            runs[index + 1].xSP - runs[index].xSP - runs[index].advanceSP
        }
        XCTAssertEqual(widths, [163840, 196608, 163840, 163840])
    }

    func testSpacingCannotAffectAnUnrelatedFontOrChangeTheQuad() {
        for invalid in [#"\fontdimen2\nullfont=3pt"#, #"\fontdimen6\font=3pt"#, #"\fontdimen2\font=7qu"#] {
            XCTAssertThrowsError(try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{\#(invalid)}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
            \begin{document}\usefont{OT1}{cmss}{m}{n}A B\end{document}
            """#), invalid)
        }
    }

    func testNewSubstitutionReextractsItsTargetButRepeatedSelectionKeepsIt() throws {
        // See sub@sfcnt and do@subst@correction. Re-extraction updates
        // the direct selector too, as observed with pLaTeX and upLaTeX.
        for (first, next, last, expected) in [
            ("n", "sl", "n", ["F-n:cmss10", "F-sl:cmss10 at 5.0pt", "F-n:cmss10 at 5.0pt"]),
            ("sl", "n", "sl", ["F-sl:cmss10", "F-n:cmss10", "F-sl:cmss10"])
        ] {
            let doc = try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
            \DeclareFontShape{OT1}{cmss}{m}{sl}{<->ssub*cmss/m/n}{}
            \newcommand\showface[1]{\usefont{OT1}{cmss}{m}{#1}\typeout{F-#1:\fontname\font}AB}
            \begin{document}
            \noindent\showface{\#(first)}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.5]cmss10}{}
            \showface{\#(next)}
            \showface{\#(last)}
            \end{document}
            """#)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, expected)
        }
    }

    func testLocalDefaultAndLateBoundProgramSeeTheScaledInstance() throws {
        let doc = try compile(#"""
        \def\setting{\fontdimen2\font=.35em }
        \DeclareFontFamily{OT1}{cmss}{\providecommand{\missing}{}\missing\providecommand{\setting}{}\setting}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.91]cmss10}{}
        \def\select#1{\fontsize{#1}{14}\usefont{OT1}{cmss}{m}{n}%
          \typeout{P-\fontname\font/\number\fontdimen2\font/\ifdefined\missing bad\else local\fi}C D}
        \begin{document}
        \noindent\select{11}\def\setting{\fontdimen2\font=2pt}\select{13}\select{11}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("P-") }, [
            "P-cmss10 at 10.01004pt/229610/local",
            "P-cmss10 at 11.83005pt/131072/local",
            "P-cmss10 at 10.01004pt/229610/local"
        ])
    }

    func testFamilyScopeSuppressesEscapeAndExpandsDoubledParametersOnce() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{%
          \ifnum\escapechar=-1 \else\badSetupScope\fi
          \providecommand{\myspacingsetting}[1]{\fontdimen2\font=##1em }\myspacingsetting{.375}}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
        \begin{document}
        \usefont{OT1}{cmss}{m}{n}A B
        \typeout{F-\number\fontdimen2\font/\number\escapechar/\ifdefined\myspacingsetting bad\else local\fi}
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, ["F-245760/92/local"])
    }

    func testInvalidFamilyDeclarationsCannotConsumeParameterMarkersOrAliasHelpers() {
        for setup in [#"\providecommand{\adjust}[1]{\fontdimen2\font=#1em }\adjust{.3}"#,
                      #"\providecommand{\adjust}[1][.3]{\fontdimen2\font=.3em }\adjust"#] {
            XCTAssertThrowsError(try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{\#(setup)}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
            \begin{document}\usefont{OT1}{cmss}{m}{n}X\end{document}
            """#))
        }
    }

    func testProvidedNamesInExtractionUseTheLiveEscapePrefix() throws {
        func select(_ name: String, preamble: String = "") throws -> PageDocument {
            try compile(#"""
            \#(preamble)
            \DeclareFontFamily{OT1}{cmss}{\providecommand{\#(name)}{}\#(name)}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
            \begin{document}\usefont{OT1}{cmss}{m}{n}X\end{document}
            """#)
        }
        XCTAssertThrowsError(try select(#"\shbox"#)) { error in
            XCTAssertTrue(String(describing: error).contains("hbox"), String(describing: error))
        }
        XCTAssertThrowsError(try select(#"\xendfoo"#))
        XCTAssertNoThrow(try select(#"\endfoo"#))
        XCTAssertNoThrow(try select(#"\ahbox"#, preamble: #"\def\ahbox{}"#))
    }

    func testUnknownCommandsInsideProvidedProgramsStillStop() {
        XCTAssertThrowsError(try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{\providecommand*\missing{\noSuchSetup}\missing}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->cmss10}{}
        \begin{document}\usefont{OT1}{cmss}{m}{n}X\end{document}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("noSuchSetup"), String(describing: error))
        }
    }

    func testMathUsesTheRequestBeforeScalingAndHonorsMathSizes() throws {
        let cases: [(String, String, Int64, [Int64])] = [
            ("", "", 573440, [655360, 458752, 655360, 655360, 458752, 327680]),
            ("", #"\fontsize{11}{13}\selectfont"#, 630784,
             [717619, 524288, 717619, 717619, 524288, 327680]),
            (#"\DeclareMathSizes{10}{12}{8}{6}"#, "", 573440,
             [786432, 524288, 786432, 786432, 524288, 393216])
        ]
        for (declare, select, textSize, mathSizes) in cases {
            let doc = try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[.875]cmss10}{}
            \renewcommand{\familydefault}{cmss}
            \#(declare)
            \begin{document}
            \noindent\#(select) A $x^2 + x_{k_j}$ Z
            \end{document}
            """#)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.filter { $0.role == "body" }.map(\.sizeSP), [textSize, textSize])
            XCTAssertEqual(runs.filter { $0.role == "math" }.map(\.sizeSP), mathSizes)
        }
    }

    func testTeXDecimalCommaScalesBeforeMeasuring() throws {
        let doc = try compile(#"""
        \DeclareFontFamily{OT1}{cmss}{}
        \DeclareFontShape{OT1}{cmss}{m}{n}{<->s*[0,91]cmss10}{}
        \begin{document}
        \fontsize{11}{14}\usefont{OT1}{cmss}{m}{n}\typeout{F-\fontname\font}AB
        \end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("F-") }, ["F-cmss10 at 10.01004pt"])
    }

    func testMalformedScalesCannotSelectTheUnscaledFace() {
        for spec in ["s*[0]cmss10", "s*[.]cmss10", "s*[.1.1]cmss10", "s*[,1.1]cmss10",
                     "s*[1", "*[1]",
                     "s*[9999999999999999]cmss10", "s*[204.8]cmss10", "s*[-1]cmss10"] {
            XCTAssertThrowsError(try compile(#"""
            \DeclareFontFamily{OT1}{cmss}{}
            \DeclareFontShape{OT1}{cmss}{m}{n}{<->\#(spec)}{}
            \begin{document}\usefont{OT1}{cmss}{m}{n}X\end{document}
            """#), spec)
        }
    }
}
