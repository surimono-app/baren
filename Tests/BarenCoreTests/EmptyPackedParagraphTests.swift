import XCTest
@testable import BarenCore

final class EmptyPackedParagraphTests: XCTestCase {
    func testClosingABoxDoesNotRunTheFormatParagraphCommand() throws {
        // LaTeX2e 2024-11-01 PL2 (the reference format). LaTeX2e
        // 2025-11-01 sets \partokencontext=2, so this first case
        // intentionally differs when using that newer format.
        try checkHeight(#"\noindent\hskip0pt"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt\par"#, lines: 1)
        try checkHeight(#"\noindent\hskip0pt plus4fill\par"#, lines: 1)
        try checkHeight(#"\noindent\hskip0pt\par\noindent Z\par"#, lines: 2)
    }

    func testVerticalMaterialInsertsAParagraphCommand() throws {
        try checkHeight(#"\noindent\hskip0pt\vskip0pt"#, lines: 1)
        try checkHeight(#"\let\step\vskip \noindent\hskip0pt\step 2pt"#, lines: 1, extra: 2)
        try checkHeight(#"\noindent\hskip0pt\hrule height1pt"#, lines: 1, extra: 1)
    }

    func testOnlyOneFinalGlueIsRemoved() throws {
        for start in [#"\noindent\hskip0pt"#, #"\noindent\penalty10000"#, #"\noindent B"#] {
            try checkHeight(start + #"\hskip0pt\par"#, lines: 2)
        }
        try checkHeight(#"\noindent\kern0pt\par"#, lines: 2)
    }

    func testZeroWidthIndentStillLeavesMaterial() throws {
        try checkHeight(#"\hskip0pt\par"#, lines: 2)
        try checkHeight(#"\indent\hskip0pt\par"#, lines: 2)
        try checkHeight(#"\hskip0pt\unskip\par"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt\unskip\par"#, lines: 1)
    }

    func testFinalGlueIsRemovedBeforeCheckingShrinkage() throws {
        // Keep the indent box but discard the glue. Passing that glue
        // to the paragraph breaker would report infinite shrinkage.
        try checkHeight(#"\hskip10pt minus1fil\par"#, lines: 2)
        try checkHeight(#"\leavevmode\hss\par"#, lines: 2)
        try checkHeight(#"\noindent\hskip10pt minus1fil\par"#, lines: 1)
        try checkHeight(#"\leavevmode\ \par"#, lines: 2)
    }

    func testAnEmptyParagraphKeepsTheContributedParskip() throws {
        // Both paragraphs contribute 5pt but only Z adds a baseline.
        try checkHeight(#"\noindent\hskip0pt\par\noindent Z\par"#, lines: 2, extra: 10, skip: 5)
    }

    func testChangingParindentAfterUnskipDoesNotLoseALine() throws {
        try checkHeight(#"\hskip0pt\unskip\parindent=7pt"#, lines: 2)
        try checkHeight(#"\hskip0pt\unskip\parindent=7pt\par\noindent Z\par"#, lines: 3)
    }

    func testRemovingTheGlueBeforeAVerticalCommandKeepsTheIndent() throws {
        try checkHeight(#"\hskip0pt\unskip\vskip2pt"#, lines: 2, extra: 2)
        try checkHeight(#"\hskip0pt\unskip\vfil"#, lines: 2)
        try checkHeight(#"\noindent\hskip0pt\vfil"#, lines: 1)
    }

    func testTheOuterParagraphKeepsOnlyRealIndentBoxes() throws {
        // In the reference DVI the baseline of Y advances by either
        // 786432sp or 1572864sp from A, depending on the middle line.
        for (body, baselines) in [(#"\noindent\hskip0pt"#, 1), (#"\hskip0pt"#, 2),
                                  (#"\hskip0pt\unskip"#, 2), (#"\noindent\hskip0pt\unskip"#, 1),
                                  (#"\hskip10pt minus1fil"#, 2), (#"\noindent\hskip10pt minus1fil"#, 1),
                                  (#"\hskip0pt\unskip\parindent=7pt"#, 2)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \font\F=cmr10\F
            \hsize=100pt \parindent=0pt \parskip=0pt \baselineskip=12pt
            \noindent A\par \#(body)\par\noindent Y\par
            \end{document}
            """#
            try check(source) { doc in
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.map(\.text), ["A", "Y"], body)
                let first = try XCTUnwrap(runs.first)
                let last = try XCTUnwrap(runs.last)
                XCTAssertEqual(last.ySP - first.ySP, Int64(baselines) * 786_432, body)
            }
        }
    }

    func testOnlyAnIndentBeforeADisplayAddsABaseline() throws {
        for (body, height) in [(#"\noindent"#, 2_479_444), (#"\noindent\hskip0pt\unskip"#, 2_479_444),
                               (#"\indent"#, 3_265_876), (#"\hskip0pt\unskip"#, 3_265_876)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}
            \begin{document}
            \font\F=cmr10\F
            \setbox0=\vbox{\hsize=100pt \parindent=0pt \parskip=0pt \baselineskip=12pt
            \abovedisplayskip=12pt \belowdisplayskip=12pt
            \abovedisplayshortskip=0pt \belowdisplayshortskip=7pt
            \noindent A\par \#(body)$$x$$B\par}
            \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
            \end{document}
            """#
            try check(source) { doc in
                XCTAssertEqual(doc.messages, ["BOX(6553600,\(height),0)"], body)
            }
        }
    }

    private func checkHeight(_ paragraph: String, lines: Int, extra: Int = 0, skip: Int = 0,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        // With 10pt cmr10 the first A is 447828sp high. The empty lines
        // that follow it have zero depth and advance by one baseline each.
        let expected = 447_828 + ((lines - 1) * 12 + extra) * 65_536
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \font\F=cmr10\F
        \setbox0=\vbox{\hsize=100pt \parindent=0pt \parskip=\#(skip)pt
        \baselineskip=12pt \lineskip=1pt \lineskiplimit=0pt
        \noindent A\par \#(paragraph)}
        \message{BOX(\number\wd0,\number\ht0,\number\dp0)}\box0
        \end{document}
        """#
        try check(source) { doc in
            XCTAssertEqual(doc.messages, ["BOX(6553600,\(expected),0)"], paragraph, file: file, line: line)
        }
    }

    private func check(_ source: String, verify: (PageDocument) throws -> Void) throws {
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            try verify(doc)
        }
    }
}
