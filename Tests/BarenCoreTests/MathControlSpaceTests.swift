import XCTest
@testable import BarenCore

final class MathControlSpaceTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let entry = #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": entry], fontProfile: .computerModern)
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
