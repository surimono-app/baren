import XCTest
@testable import BarenCore

final class LastIndentBoxTests: XCTestCase {
    func testAutomaticIndentIsAnEmptyHorizontalBox() throws {
        for width in [0, 12] {
            try check(#"\hskip0pt\unskip"#, indent: width, width: width)
            try check(#"\indent"#, indent: width, width: width)
        }
    }

    func testWidthIsFixedAtParagraphStart() throws {
        try check(#"\hskip0pt\unskip\parindent=5pt"#, width: 0)
        try check(#"\hskip0pt\unskip\parindent=0pt"#, indent: 12, width: 12)
    }

    func testLastboxConsumesTheIndentOnlyOnce() throws {
        try check(#"\hskip0pt\unskip\setbox4=\lastbox"#, width: nil)
        try check(#"\noindent"#, width: nil)
    }

    func testGlueKernAndPenaltyHideTheIndent() throws {
        for tail in [#"\hskip0pt"#, #"\hskip0pt\unskip\kern0pt"#, #"\hskip0pt\unskip\penalty0"#] {
            try check(tail, width: nil)
        }
        try check(#"\hskip0pt\unskip\kern0pt\unkern"#, width: 0)
        try check(#"\hskip0pt\unskip\penalty0\unpenalty"#, width: 0)
    }

    func testVerticalKernDoesNotStartAnIndentedParagraph() throws {
        try check(#"\kern0pt"#, width: nil)
    }

    func testNonBoxNodesAndResumingAfterDisplayDoNotExposeTheIndent() throws {
        for tail in [#"\vadjust{}"#, #"\discretionary{}{}{}"#, #"$ $"#] {
            try check(#"\hskip0pt\unskip"# + tail, width: nil)
        }
        try check(#"\indent A$$x$$"#, width: nil)
    }

    func testTakingALaterBoxExposesTheIndent() throws {
        try check(#"\hskip0pt\unskip\hbox{Q}\setbox4=\lastbox"#, width: 0)
        try check(#"\hskip0pt\unskip\hbox{\hbox{Q}\setbox4=\lastbox}\setbox4=\lastbox"#, width: 0)
    }

    func testTakingABoxInsideAnEmptyHBoxLeavesTheOuterIndentAlone() throws {
        try check(#"\hskip0pt\unskip\setbox3=\hbox{\setbox4=\lastbox}"#, width: 0)
    }

    private func check(_ start: String, indent: Int = 0, width: Int?,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \font\F=cmr10\F
        \setbox0=\vbox{\hsize=100pt \parindent=\#(indent)pt \parskip=0pt
        \noindent A\par \#(start)\setbox2=\lastbox
        \ifvoid2\message{VOID}\else
          \ifhbox2\message{H(\number\wd2,\number\ht2,\number\dp2)}\else\message{V}\fi
        \fi Z\par}
        \box0
        \end{document}
        """#
        let expected = width.map { "H(\($0 * 65_536),0,0)" } ?? "VOID"
        let settings = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": settings],
                                        fontProfile: .computerModern, engineProfile: profile)
            XCTAssertEqual(doc.messages, [expected], start, file: file, line: line)
        }
    }
}
