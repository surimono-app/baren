import XCTest
@testable import BarenCore

final class InlineFamilyCommandTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"""
        \documentclass{baren}
        \pagestyle{empty}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{SP=\number\wd0/\number\ht0/\number\dp0}\box0\par}
        \#(preamble)
        \begin{document}
        \#(body)
        \end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    // Integer box dimensions (width/height/depth) from latex, article, 10 pt.
    func testNestedInlineFamiliesAndMathStyleSizes() throws {
        let doc = try compile(#"""
        \probe{A\texttt{Proof 12 -- Office ffi}Z}
        \probe{\textit{f}\textrm{f\textit{ff}fi}X}
        \probe{\textbf{A\texttt{B {\itshape Ci}D}E}X}
        \probe{\textsf{abc\texttt{F}\textrm{i}}X}
        \probe{$A_{\textsf{abc}}+Y^{\texttt{12}}$}
        \probe{$A+\textrm{B 2}+C$}
        """#)
        XCTAssertEqual(doc.messages, [
            "SP=8461361/447828/0", "SP=1936588/455111/127431", "SP=3276780/449650/0",
            "SP=1980644/455111/0", "SP=3535295/638323/229377", "SP=3619126/447828/54613",
        ])
    }

    func testDaggerAliasesAreOrdinaryInMathAndUseTextSymbolsOutsideIt() throws {
        let doc = try compile(#"""
        \probe{A\dag{}x\ddag{}Y}
        \probe{$a\dag b$}
        \probe{$a\dagger b$}
        \probe{$a\ddag b$}
        \probe{$a\ddagger b$}
        \probe{$^{\ast}A^{\dag}B^{\ddag}C$}
        \probe{$\dag_{\ddag}^{\dag}\cdot\ddag$}
        """#)
        XCTAssertEqual(doc.messages, [
            "SP=1911328/451360/127400", "SP=918945/455111/127431", "SP=1210209/455111/127431",
            "SP=918945/455111/127431", "SP=1210209/455111/127431", "SP=2384192/556402/0",
            "SP=1328918/633512/286896",
        ])
    }

    func testRobustCommandsKeepLocalDeclarationsAndUserRedefinitions() throws {
        let doc = try compile(#"""
        \makeatletter\protected@edef\memo{\texttt{A}\dag}\makeatother
        \probe{\memo}
        \probe{\texttt{A}\dag}
        \probe{\texttt{\textrm{A}}A}
        \probe{AA}
        \renewcommand{\texttt}[1]{\typeout{override=#1}}\texttt{X}
        """#)
        XCTAssertEqual(doc.messages.count, 5)
        XCTAssertEqual(doc.messages.first, doc.messages.dropFirst().first)
        XCTAssertEqual(doc.messages.dropFirst(2).first, doc.messages.dropFirst(3).first)
        XCTAssertEqual(doc.messages.last, "override=X")
    }

    func testSeriesAndNormalFontApplyTheSameCorrectionRulesAsShapeCommands() throws {
        let doc = try compile(#"""
        \def\width#1{\setbox0=\hbox{#1}\typeout{WIDTH=\number\wd0}\box0\par}
        \width{\textbf{Y}X}
        \width{\textbf{Y}, X}
        \width{\textbf{Y\nocorr}X}
        \width{{\itshape f\textnormal{X}}Y}
        \width{{\bfseries \textmd{Y}Z}}
        """#)
        XCTAssertEqual(doc.messages, ["WIDTH=1080158", "WIDTH=1461815", "WIDTH=1061317",
                                      "WIDTH=1322918", "WIDTH=968474"])
    }

    func testTextCommandCanStartAParagraphInAPackedVerticalBox() throws {
        let doc = try compile(#"""
        \setbox0=\vbox{\parindent=0pt \textbf{Y}X\par}
        \setbox1=\vbox{\parindent=0pt \texttt{abc}\par}
        \box0\box1
        """#)
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text), ["Y", "X", "a", "b", "c"])
        XCTAssertEqual(runs.map(\.texFont), ["cmbx10", "cmr10", "cmtt10", "cmtt10", "cmtt10"])
    }

    func testExpandedParagraphEndInPackedTextCommandDoesNotCorrectTheNextLine() throws {
        for (command, height, font) in [("textbf", 1236082, "cmbx10"), ("textit", 1234260, "cmti10")] {
            let doc = try compile(#"""
            \def\finish{\par}
            \setbox4=\vbox{\hsize=220pt\parskip=0pt plus1pt\baselineskip=12pt\centering
              \\#(command){Sea\finish}\par Z\par}
            \typeout{BOX=\number\ht4/\number\dp4}
            \box4
            """#)
            XCTAssertEqual(doc.messages, ["BOX=\(height)/0"])
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text), ["S", "e", "a", "Z"])
            XCTAssertEqual(runs.map(\.texFont), [font, font, font, "cmr10"])
        }
    }

    func testTextFontArgumentStillRejectsALiteralParagraph() throws {
        XCTAssertThrowsError(try compile(#"\setbox4=\vbox{\textbf{Sea\par}Z\par}\box4"#)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended"), "\($0)")
        }
    }

    func testUnavailableFamilyAndUndefinedContentStillFail() {
        XCTAssertThrowsError(try compile(#"\textsf{a\unknowncommand b}"#)) {
            XCTAssertTrue(String(describing: $0).contains(#"\unknowncommand"#))
        }
        XCTAssertThrowsError(try compile(#"\renewcommand{\ttdefault}{unknownfamily}\texttt{A}"#)) {
            XCTAssertTrue(String(describing: $0).contains("unknownfamily"))
        }
        XCTAssertThrowsError(try compile(#"\textbf{\textsf{\itshape X}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("OT1/cmss/bx/it"))
        }
    }
}
