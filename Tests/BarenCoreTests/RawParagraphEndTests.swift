import XCTest
@testable import BarenCore

final class RawParagraphEndTests: XCTestCase {
    func testRawParEndRetainsTheLastGlueBeforeTheBreak() throws {
        try checkHeight(#"\noindent\hskip0pt\RawParEnd"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt plus4fill\RawParEnd"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt\par"#, lines: 1)
        try checkHeight(#"\noindent\hskip0pt\endgraf"#, lines: 1)
    }

    func testFinalLeaderIsNotPaintedButCanStillMakeAnEmptyLine() throws {
        for leader in [#"\leaders\hbox{.}\hskip20pt"#, #"\xleaders\hbox{q}\hfill"#] {
            let body = #"\noindent"# + leader
            try checkHeight(body + #"\par"#, lines: 1)
            try checkHeight(body + #"\RawParEnd"#, lines: 2)
            try checkHeight(body, lines: 2)
        }
    }

    func testAnOuterRawParagraphContributesItsLineAndEntersVerticalMode() throws {
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for tail in [#"\hskip0pt"#, #"\leaders\hbox{.}\hskip20pt"#] {
            for (end, distance) in [(#"\par"#, 12), (#"\RawParEnd"#, 24)] {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\begin{document}
                \font\F=cmr10\F\parskip=0pt \baselineskip=12pt
                \noindent A\par\noindent\#(tail)\#(end)\ifvmode\else\bad\fi
                \noindent B\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                            fontProfile: .computerModern)
                let runs = try XCTUnwrap(doc.pages.first).runs
                XCTAssertEqual(runs.map(\.text).joined(), "AB")
                let a = try XCTUnwrap(runs.first { $0.text == "A" })
                let b = try XCTUnwrap(runs.first { $0.text == "B" })
                XCTAssertEqual(b.ySP - a.ySP, Int64(distance) * 65_536, tail + end)
            }
        }
    }

    func testFormatAndRawAliasesHaveDifferentIdentities() throws {
        let setup = #"""
        \ExplSyntaxOn
        \ifdefined\tex_par:D\else\bad\fi
        \ifx\tex_par:D\RawParEnd\else\bad\fi
        \ifx\para_raw_end:\RawParEnd\else\bad\fi
        \ifx\para_end:\par\else\bad\fi
        \ifx\par\RawParEnd\bad\fi
        \let\finish\tex_par:D
        \ExplSyntaxOff
        """#
        try checkHeight(#"\noindent\hskip0pt\finish"#, lines: 2, setup: setup)
    }

    func testLineNumbersCanRecognizeAndRestoreTheFormatParagraph() throws {
        // Line number packages save @@par and only replace an unmodified par.
        let setup = #"""
        \makeatletter
        \let\@@@par\@@par
        \def\linenumberpar{\let\seen\relax\@@@par}
        \let\@@par\linenumberpar
        \ifx\par\@@@par\let\par\linenumberpar\fi
        \setbox2=\vbox{\noindent B\par\ifx\seen\relax\else\bad\fi}
        \let\@@par\@@@par
        \ifx\par\linenumberpar\let\par\@@@par\fi
        \ifx\par\endgraf\else\bad\fi
        \makeatother
        """#
        try checkHeight(#"\noindent\hskip0pt\par"#, lines: 1, setup: setup)
    }

    func testOnlyTheOriginalNameCanRegainPrimitiveIdentity() throws {
        let setup = #"""
        \ifpdfprimitive\par\bad\fi
        \ifpdfprimitive\RawParEnd\bad\fi
        {\let\par\RawParEnd\ifpdfprimitive\par\else\bad\fi}
        \ifpdfprimitive\par\bad\fi
        """#
        try checkHeight(#"\noindent\hskip0pt\par"#, lines: 1, setup: setup)
    }

    func testPrintingTheSavedPrimitiveRespectsEscapechar() throws {
        for value in [92, 33, -1] {
            let setup = #"""
            \escapechar=\#(value)\relax
            \edef\actual{\meaning\RawParEnd}\edef\expected{\string\par}
            \ifx\actual\expected\else\bad\fi
            """#
            try checkHeight(#"\noindent\hskip0pt\RawParEnd"#, lines: 2, setup: setup)
        }
    }

    func testTheSavedPrimitiveSurvivesLocalRedefinitions() throws {
        let setup = #"\let\finish\RawParEnd{\let\finish\par}\def\RawParEnd{Q}"#
        try checkHeight(#"\noindent\hskip0pt\finish"#, lines: 2, setup: setup)
        try checkHeight(#"\noindent\hskip0pt\csname tex_par:D\endcsname"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt\finish"#, lines: 1, setup: #"\let\finish\par\let\par\RawParEnd"#)
    }

    func testInsertedParagraphsUseTheCurrentMeaningOfPar() throws {
        let setup = #"\let\par\RawParEnd"#
        try checkHeight(#"\noindent\hskip0pt\vskip2pt"#, lines: 2, extra: 2, setup: setup)
        try checkHeight(#"\noindent\hskip0pt\hrule height1pt"#, lines: 2, extra: 1, setup: setup)
        try checkHeight(#"\noindent\hskip0pt"# + "\n\n", lines: 2, setup: setup)
    }

    func testRawEndIsInertInVerticalAndRestrictedHorizontalMode() throws {
        try checkHeight(#"\RawParEnd\RawParEnd"#, lines: 1)
        try checkHeight(#"\noindent\hbox{B\RawParEnd C}\par"#, lines: 2)
        try checkHeight(#"\noindent\RawParEnd"#, lines: 1)
    }

    private func checkHeight(_ paragraph: String, lines: Int, extra: Int = 0, setup: String = "",
                             file: StaticString = #filePath, line: UInt = #line) throws {
        // With 10pt cmr10 the first A is 447828sp high. The empty lines
        // that follow it have zero depth and advance by one baseline each.
        let expected = 447_828 + ((lines - 1) * 12 + extra) * 65_536
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \font\F=cmr10\F
        \#(setup)
        \setbox0=\vbox{\hsize=100pt \parindent=0pt \parskip=0pt
        \baselineskip=12pt \lineskip=1pt \lineskiplimit=0pt
        \noindent A\par \#(paragraph)}
        \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
        \end{document}
        """#
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, ["BOX(6553600,\(expected),0)"], paragraph, file: file, line: line)
        }
    }
}
