import XCTest
@testable import BarenCore

final class MathFontIdentifierTests: XCTestCase {
    private func compile(_ body: String) throws -> CompilationOutput {
        let source = #"\documentclass{probe}\pagestyle{empty}\begin{document}"#
            + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern)
    }

    func testLocalTextFamilyChangesMathGlyphsButNotScriptFontsOrLaterFormulas() throws {
        let result = try compile(#"""
        \def\done{\typeout{DONE}}{\ttfamily$\fam0\afterassignment\done\textfont0=\font
        \typeout{LOCAL:\fontname\textfont0/\fontname\scriptfont0}A_1\mathchar46B$}%
        \typeout{AFTER:\fontname\textfont0}$12$
        """#)
        XCTAssertEqual(result.document.messages, ["DONE", "LOCAL:cmtt10/cmr7", "AFTER:cmr10"])
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "A1.B12")
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmtt10", "cmr7", "cmtt10", "cmtt10", "cmr10", "cmr10"])
    }

    func testNestedSizeChangeInstallsFamilyZeroGlobally() throws {
        let result = try compile(#"""
        {\ttfamily$\fam0\textfont0\font\typeout{OUTER:\fontname\textfont0}A%
        \hbox{\fontsize{9pt}{11pt}\selectfont$\typeout{INNER:\fontname\textfont0}1$}%
        \typeout{AFTER:\fontname\textfont0}AB$}
        """#)
        XCTAssertEqual(result.document.messages, ["OUTER:cmtt10", "INNER:cmr9", "AFTER:cmr10"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmr10", "cmr9", "cmr10", "cmr10"])
    }

    func testDisplayTypewriterUsesItsPhysicalFontThroughANestedFormulaOfTheSameSize() throws {
        let result = try compile(#"""
        {\ttfamily$$\fam0\textfont0\font A\hbox{$12$}B\mathchar126\mathchar60$$}
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "A12B~<")
        XCTAssertEqual(runs.compactMap(\.texFont), Array(repeating: "cmtt10", count: 6))
    }

    func testUnsupportedTextFontChangesStopAtTheAssignment() throws {
        let cases = [
            (#"{\ttfamily$\textfont1\font A$}"#, "Only textfont family zero"),
            (#"{\ttfamily$X\textfont0\font A$}"#, "Only a local textfont assignment"),
            (#"{\ttfamily$ {\textfont0\font A}$}"#, "Only a local textfont assignment"),
            (#"{\ttfamily$\global\textfont0\font A$}"#, "Invalid assignment after global prefix"),
            (#"$\textfont0\font X$"#, "requires a stock upright typewriter font"),
            (#"{\ttfamily$\textfont0\nullfont A$}"#, "Expected the current Computer Modern text font")
        ]
        for (input, diagnostic) in cases {
            XCTAssertThrowsError(try compile(input), input) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(error)")
            }
        }
    }

    func testSelectedSizesAreExecutableAndCanBeSaved() throws {
        let result = try compile(#"""
        \typeout{BEFORE:\expandafter\string\the\textfont0}
        $x$
        \let\reg\scriptfont
        \edef\op{\the\textfont0}\edef\script{\the\reg0}
        \edef\opcopy{\expandafter\the\op}
        \expandafter\let\expandafter\saved\the\textfont0
        \expandafter\ifx\op\saved\typeout{SAME}\fi
        \typeout{OP:\expandafter\meaning\op}
        \typeout{SCRIPT:\expandafter\string\script}
        {\expandafter\def\csname OT1/cmr/m/n/10\endcsname{ZZ}
        \opcopy A\script B\the\scriptscriptfont0 C}
        """#)
        XCTAssertEqual(result.document.messages,
                       [#"BEFORE:\nullfont"#, "SAME", "OP:select font cmr10", #"SCRIPT:\OT1/cmr/m/n/7"#])
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "xABC")
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmmi10", "cmr10", "cmr7", "cmr5"])
    }

    func testFrozenIdentifiersAreDefinedIncludingTheNullFamily() throws {
        let result = try compile(#"""
        $a$
        \edef\op{\the\textfont0}\edef\smallop{\the\scriptfont0}\edef\unused{\the\textfont15}
        \def\same#1#2{\ifx#1#2\typeout{SAME}\else\typeout{DIFF}\fi}
        \def\pair#1{\expandafter\same\smallop#1}
        \expandafter\pair\op
        \expandafter\same\op\unknown
        \expandafter\ifdefined\op\typeout{DEFINED}\fi
        \expandafter\same\unused\nullfont
        \def\nullfont{Z}
        \typeout{NULL:\expandafter\meaning\unused}
        \typeout{FONT:\expandafter\fontname\unused}
        """#)
        XCTAssertEqual(result.document.messages,
                       ["DIFF", "DIFF", "DEFINED", "SAME", "NULL:select font nullfont", "FONT:nullfont"])
    }

    func testFontIdentifiersAreNeverWritableControlSequences() throws {
        for command in [#"\def#1{X}"#, #"\let#1\relax"#, #"\chardef#1=66"#,
                        #"\futurelet#1\relax X"#, #"\read0 to#1"#, #"\font#1=cmr10"#] {
            for number in ["0", "15"] {
                let input = #"$x$\def\attempt#1{"# + command + #"}\expandafter\attempt\the\textfont"# + number + " X"
                XCTAssertThrowsError(try compile(input), input) { error in
                    XCTAssertTrue(String(describing: error).contains("Expected a control sequence"), "\(input) \(error)")
                }
            }
        }
    }

    func testCsnameAndOutOfRangeFamiliesDoNotCoerceFontTokens() throws {
        XCTAssertThrowsError(try compile(#"$x$\csname\the\textfont0\endcsname"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Invalid csname token"), "\(error)")
        }
        for bad in ["-1", "16"] {
            XCTAssertThrowsError(try compile(#"$x$\the\scriptfont"# + bad + " X")) { error in
                XCTAssertTrue(String(describing: error).contains("Invalid math family register"), "\(error)")
            }
        }
    }
}
