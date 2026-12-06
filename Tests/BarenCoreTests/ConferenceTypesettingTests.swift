import XCTest
@testable import BarenCore

final class ConferenceTypesettingTests: XCTestCase {
    // Integers and dimensions below are emitted by pdfLaTeX in sp using cmr10.
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\begin{document}"# + body + #"\end{document}"#
        ], fontProfile: .computerModern)
    }

    func testInterwordParametersFollowThePhysicalFontAndSurviveGroups() throws {
        let doc = try compile(#"""
        \newsavebox{\sample}
        \def\measure{\sbox{\sample}{a a}\typeout{\the\fontdimen2\font/\the\wd\sample}}
        \measure
        {\fontdimen2\font=6pt \fontdimen3\font=1pt \global\fontdimen4\font=.5pt\measure
         {\bfseries\measure}\typeout{\the\fontdimen3\font/\the\fontdimen4\font}}
        \measure
        {\hbadness=1350\typeout{\the\hbadness}}\typeout{\the\hbadness}
        """#)
        XCTAssertEqual(doc.messages, ["3.33333pt/13.33336pt", "6.0pt/16.00003pt", "3.83331pt/15.01376pt",
                                      "1.0pt/0.5pt", "6.0pt/16.00003pt", "1350", "1000"])
    }

    func testFontParameterSetInPackedParagraphSurvivesTheEnclosingFloat() throws {
        let cls = #"""
        \ProvidesClass{floatprobe}
        \textwidth=150pt\textheight=120pt\onecolumn
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        """#
        let source = #"""
        \documentclass{floatprobe}
        \begin{document}
        \newbox\probe
        \def\measure{\setbox\probe=\hbox{a a}\typeout{\the\fontdimen2\font/\the\wd\probe}}
        \measure
        \begin{figure}\setbox0=\vbox{\noindent x\fontdimen2\font=6pt y\par}\box0\end{figure}
        \measure Text.
        \end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "floatprobe.cls": cls],
                                    fontProfile: .computerModern)
        XCTAssertEqual(doc.messages, ["3.33333pt/13.33336pt", "6.0pt/16.00003pt"])
    }

    func testVtopReferencePointAndRepackedAlignmentRows() throws {
        let doc = try compile(#"""
        \baselineskip=12pt
        \setbox0=\vtop{\halign{&\hfil#\hfil\cr mm\cr g\crcr}}
        \typeout{\number\wd0/\number\ht0/\number\dp0}
        \setbox2=\vtop{\vskip3pt\hbox{A}}
        \typeout{\number\wd2/\number\ht2/\number\dp2}
        \setbox4=\vtop to 25pt{\hbox{A}\vfil\hbox{g}}
        \typeout{\number\wd4/\number\ht4/\number\dp4}
        \noindent\copy0\copy2\copy4
        """#)
        XCTAssertEqual(doc.messages, ["1092270/282168/913863", "491521/0/644436", "491521/447828/1318003"])
    }

    func testHalignSharesMeasuredColumnWidthsAndSetsTabskipToTheRequestedExtent() throws {
        let doc = try compile(#"""
        \baselineskip=12pt
        \newbox\probe
        \setbox\probe=\vbox{\tabskip=2pt\halign{\hfil#&\tabskip=3pt#\hfil\cr
          A&bbb\cr WWW&g\crcr}}
        \typeout{\number\wd\probe/\number\ht\probe/\number\dp\probe}
        \setbox\probe=\vtop{\tabskip=0pt plus1fil\halign to 90pt{\hfil#\hfil&&#\hfil\cr
          A&B&C\cr www&\omit ggg\cr}}
        \typeout{\number\wd\probe/\number\ht\probe/\number\dp\probe}
        """#)
        XCTAssertEqual(doc.messages, ["3571720/1241543/127431", "5898240/447828/913863"])
    }

    func testExtraTabInANonrepeatingHalignIsDiagnosed() throws {
        XCTAssertThrowsError(try compile(#"\setbox0=\vbox{\halign{#&#\cr A&B&C\cr}}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("Extra alignment tab"))
        }
    }
}
