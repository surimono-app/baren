import XCTest
@testable import BarenCore

final class MathControlSpaceTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let entry = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": entry], fontProfile: .computerModern)
    }

    func testIgnoreSpacesKeepsTheNextMathTokenAndStopsAtControlSpace() throws {
        for (actual, expected) in [
            (#"\sum\ignorespaces\limits^{\ignorespaces 2}"#, #"\sum\limits^2"#),
            (#"\begin{array}{cc}a\ignorespaces&\ignorespaces b\end{array}"#, #"\begin{array}{cc}a&b\end{array}"#),
            (#"\ignorespaces\blanks x\skipit\space y\skipit"#, "xy"),
            (#"\skipit\ \blanks x\ignorespaces\relax y"#, #"\ xy"#),
            (#"x\skipit^2\ignorespaces_i"#, "x^2_i"),
            (#"{\def\ignorespaces{9}\skipit\ignorespaces}3"#, "{9}3"),
            (#"\ignorespaces\iffalse x\else a\fi\ignorespaces\empty"#, "a"),
        ] {
            let preamble = #"\def\blanks{\space\space}\let\skipit\ignorespaces\noindent X $"#
            let doc = try compile(preamble + actual + "$ Y.")
            let reference = try compile(preamble + expected + "$ Y.")
            XCTAssertEqual(try doc.classicDVI(), try reference.classicDVI(), actual)
        }
    }

    func testUnskipRemovesTheLastGlueWithoutCrossingGroupsOrEquationTags() throws {
        for (actual, expected) in [
            (#"$A\mskip3mu\unskip B$"#, "$AB$"),
            (#"$x\hskip1pt\unskip^2$"#, "$x^2$"),
            (#"$x\hskip1pt\write16{saved}\unskip y$"#, #"$x\hskip1pt\write16{saved}y$"#),
            (#"$A\hskip2pt\mskip4mu\unskip\ignorespaces\unskip B$"#, "$AB$"),
            (#"$A\hskip2pt{\unskip}\unskip B$"#, #"$A\hskip2pt{}B$"#),
            (#"$A\hskip2pt\penalty7\unskip B$"#, #"$A\hskip2pt\penalty7B$"#),
            (#"$A\hfil\let\pop\unskip\pop B$"#, "$AB$"),
            (#"$$A\hskip2pt\eqno\unskip(1)\hskip8pt\unskip$$"#, #"$$A\hskip2pt\eqno(1)$$"#),
            (#"\begin{equation}x=1\hskip7pt\\,\end{equation}"#,
             #"\begin{equation}x=1\nobreak\hfil\break,\end{equation}"#)
        ] {
            let doc = try compile(#"\noindent Start "# + actual + " End.")
            let reference = try compile(#"\noindent Start "# + expected + " End.")
            XCTAssertEqual(try doc.classicDVI(), try reference.classicDVI(), actual)
        }
        XCTAssertThrowsError(try compile(#"$x^\unskip y$"#))
    }

    func testUnskipMakesThePreviousKernAndSkipObservable() throws {
        let doc = try compile(#"""
        \def\record{\edef\seen{\number\lastkern/\number\lastskip}\typeout{\seen}}
        \noindent $i\kern3pt\hskip2pt\hskip1pt\record\unskip\record\unskip\record\unskip\record j$
        """#)
        XCTAssertEqual(doc.messages, ["0/65536", "0/131072", "196608/0", "196608/0"])
    }

    func testIgnoreSpacesPreservesTheLastKernAndSkip() throws {
        let doc = try compile(#"""
        \def\record{\ignorespaces\edef\seen{\number\lastkern/\number\lastskip}\typeout{\seen}}
        \noindent $i\kern3pt\record j\hskip2pt plus 1pt\record k$
        """#)
        XCTAssertEqual(doc.messages, ["196608/0", "0/131072"])
    }

    func testIgnoreSpacesIsNotAMathField() {
        for body in [#"x^\ignorespaces 2"#, #"x_\ignorespaces{2}"#, #"\mathord\ignorespaces{X}"#,
                     #"\mathaccent"705E \ignorespaces a"#, #"\overline\ignorespaces 2"#, #"\mathop\ignorespaces X"#,
                     #"\underline\ignorespaces x"#, #"\mathbin\ignorespaces+"#] {
            XCTAssertThrowsError(try compile("A $" + body + "$ B"), body) {
                XCTAssertTrue(String(describing: $0).contains("ignorespaces"), "\($0)")
            }
        }
    }

    func testControlSpaceIsCapturedFromTheSurroundingTextFont() throws {
        let result = try compile(#"""
        \def\measure#1{\setbox0=\hbox{$#1$}\typeout{\number\wd0}}
        \measure{ }\measure{\ }\measure{\ \ }\measure{\displaystyle\ }\measure{\scriptstyle\ }\measure{\scriptscriptstyle\ }
        {\spaceskip=8pt plus 5fil minus 2pt\measure{\ }}
        {\xspaceskip=9pt plus 4pt\measure{\ }}
        {\spaceskip=0pt plus 3fil\measure{\ }}
        {\fontdimen2\font=7pt\measure{\ }}
        X
        """#)
        XCTAssertEqual(result.messages, ["0", "218453", "436906", "218453", "218453", "218453",
                                        "524288", "218453", "0", "458752"])
    }

    func testStretchShrinkAndAliasUseNormalPhysicalGlue() throws {
        func coordinates(_ insertion: String, spread: String) throws -> [Int64] {
            let source = #"\spaceskip=8pt plus 5fil minus 2pt\let\oldspace=\ \noindent\hbox spread "# + spread
                + #"{$x"# + insertion + #"y$\hskip0pt plus 1fil minus 2pt X}Z"#
            return try compile(source).pages[0].runs.map(\.xSP)
        }
        for spread in ["12pt", "-2pt"] {
            let explicit = try coordinates(#"\hskip8pt plus 5fil minus 2pt "#, spread: spread)
            XCTAssertEqual(try coordinates(#"\ "#, spread: spread), explicit)
            XCTAssertEqual(try coordinates(#"\oldspace "#, spread: spread), explicit)
        }
    }

    func testExpressionOnlyAPIUsesTheTextSizeEvenInAScriptStyle() throws {
        let metrics = try EngineJob.fixedFontMetrics.get()
        let glue = try XCTUnwrap(metrics.interwordGlue(at: 655360))
        let space = try DisplayMath.typeset(#"\scriptscriptstyle\ "#, sizeSP: 655360, metrics: metrics)
        XCTAssertEqual(space.widthSP, glue.space)
    }

    func testEscapedEndlineAndTabUseTheControlSpaceDefinition() throws {
        // The tokenizer must also recognize a literal end of line. There
        // is a single control space even with a two-byte line ending.
        for boundary in ["\n", "\r\n", "\t", "^^M", "^^I"] {
            let doc = try compile(#"""
            \typeout{DEF=\meaning\^^M/\meaning\^^I}
            \setbox0=\hbox{A\ \relax B}
            \setbox1=\hbox{A\\#(boundary)\relax B}
            \typeout{DIFF=\number\dimexpr\wd1-\wd0\relax}
            \noindent\box1
            """#)
            XCTAssertEqual(doc.messages, [#"DEF=macro:->\ /macro:->\ "#, "DIFF=0"], boundary.debugDescription)
            XCTAssertEqual(doc.pages[0].runs.prefix(2).map(\.text).joined(), "AB")
        }
    }

    func testPlainBracketCommandsRespectDefinitionsAndGrouping() throws {
        let doc = try compile(#"""
        \pagestyle{empty}\noindent
        \lbrack A\rbrack{\def\lbrack{(}\def\rbrack{)}$\lbrack B\rbrack$}%
        $\left\lbrack C\right\rbrack$
        """#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text).joined(), "[A](B)[C]")
        XCTAssertEqual(runs.first?.source?.file, "<Baren supplementary symbols>")
        XCTAssertEqual(runs.first { $0.text == "A" }?.source?.file, "main.tex")
    }

    func testDelimiterScannerSkipsRelaxIncludingReboundNames() throws {
        let doc = try compile(#"""
        \pagestyle{empty}\noindent
        {\let\lbrack\relax\let\saved\downarrow\let\downarrow\relax
         $\left\lbrack\relax (x\saved y\right\downarrow )$}%
        $\left\lbrack z\right\rbrack$
        """#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "(x↓y)[z]")
    }

    func testControlEndlineKeepsAFollowingBlankButTabSkipsIt() throws {
        let doc = try compile(#"""
        \setbox0=\hbox{A\ B}
        \setbox1=\hbox{A\^^M B}
        \setbox2=\hbox{A\^^I B}
        \typeout{CR=\number\dimexpr\wd1-\wd0\relax,TAB=\number\dimexpr\wd2-\wd0\relax}
        \noindent\box1\box2
        """#)
        XCTAssertEqual(doc.messages, ["CR=218453,TAB=0"])
    }

    func testMathOnlySymbolsFailInText() {
        for command in [#"\uparrow"#, #"\oplus"#] {
            XCTAssertThrowsError(try compile("A" + command + " B"), command)
        }
    }
}
