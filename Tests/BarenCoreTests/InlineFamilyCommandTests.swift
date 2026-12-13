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

    func testUnavailableFamilyAndUndefinedContentStillFail() {
        XCTAssertThrowsError(try compile(#"\textsf{a\unknowncommand b}"#))
        XCTAssertThrowsError(try compile(#"\renewcommand{\ttdefault}{unknownfamily}\texttt{A}"#))
    }
}
