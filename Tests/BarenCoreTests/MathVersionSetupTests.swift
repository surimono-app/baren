import XCTest
@testable import BarenCore

final class MathVersionSetupTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> CompilationOutput {
        let definitions = #"""
        \documentclass{probe}\makeatletter
        \def\B{\let\@nomath\@gobble\mathversion{bold}}
        \def\checkoperator{\typeout{F:\fontname\textfont0}}
        \def\large{\fontsize{12pt}{14pt}\selectfont}
        """#
        let source = definitions + "\n" + preamble + "\n" + #"\pagestyle{empty}\begin{document}"#
            + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern)
    }

    func testSuppressedGuardInvalidatesTheNextSetupWithoutChangingTheOuterList() throws {
        let result = try compile(#"""
        $a\B\checkoperator b$\checkoperator
        $a\begingroup\B\checkoperator b\endgroup c$\checkoperator
        """#)
        XCTAssertEqual(result.document.messages, Array(repeating: "F:cmr10", count: 4))
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                       Array(repeating: "cmmi10", count: 5))
    }

    func testVerticalBoxRestoresTheOuterMathVersionBeforeItsNextNode() throws {
        for kind in ["vbox", "vtop"] {
            let result = try compile(#"""
            \setbox1=\\#(kind){{\mathversion{bold}\setbox2\hbox{$x$}\checkoperator}
              \checkoperator\hbox{$1a$}}\checkoperator
            \noindent X\box1 $2b$\checkoperator
            """#)
            XCTAssertEqual(result.document.messages, ["F:cmbx10", "F:cmr10", "F:cmr10", "F:cmr10"], kind)
            XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                           ["cmr10", "cmr10", "cmmi10", "cmr10", "cmmi10"], kind)
        }
    }

    func testVerticalTitleRestoresTheVersionEvenWithoutAnInnerFormula() throws {
        let result = try compile(#"""
        \mathversion{bold}\setbox0\hbox{$x$}
        \setbox1=\vbox{{\large\bfseries\mathversion{normal}Title\par}
          \checkoperator\hbox{$1$}}\checkoperator\noindent\box1
        """#)
        XCTAssertEqual(result.document.messages, ["F:cmbx10", "F:cmbx10"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).last?.texFont, "cmbx10")
    }

    func testVerticalRestorationRunsTheCurrentAfterGroupBinding() throws {
        let result = try compile(#"""
        \def\glb@settings{\typeout{RESTORE}}
        \setbox1=\vbox{{\mathversion{bold}}\typeout{NEXT}}\noindent X
        """#)
        XCTAssertEqual(result.document.messages, ["RESTORE", "NEXT"])
    }

    func testNestedFormulaInstallsThenRestoresTheMathVersion() throws {
        let result = try compile(#"$a\begingroup\B\checkoperator\hbox{$\checkoperator b$}\checkoperator\endgroup c\checkoperator$"#)
        XCTAssertEqual(result.document.messages, ["F:cmr10", "F:cmbx10", "F:cmbx10", "F:cmr10"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont), ["cmmi10", "cmmib10", "cmmi10"])
    }

    func testRestorationRunsTheLiveSizeHookWithTheInstalledRegisters() throws {
        let result = try compile(#"""
        $a+\hbox{\large $x$}b$ $Y$\par
        {\boldmath $W$} $z$
        """#, preamble: #"""
        \every@math@size{\typeout{STALE}}
        \newtoks\install
        \install{\setbox0=\hbox{$X$}\typeout{HOOK:\f@size/\fontname\textfont0/\number\wd0}}
        \let\every@math@size\install
        """#)
        XCTAssertEqual(result.document.messages, [
            "HOOK:10/cmr10/594374", "HOOK:12/cmr12/700911", "HOOK:10/cmr10/594374",
            "HOOK:10/cmbx10/671739", "HOOK:10/cmr10/594374"
        ])
    }

    func testKernelDelimiterWrappersAndLiveSizes() throws {
        let result = try compile(#"""
        $\bigl(x\bigr)\Bigl[x\Bigr]\biggl\{x\biggr\}\Biggl(x\Biggr)$
        {\def\big#1{Z}$\bigl(X\bigr)$}
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.texFont == "cmex10" }.count, 8)
        XCTAssertEqual(String(runs.suffix(3).map(\.text).joined()), "ZXZ")
    }

    func testUnknownVersionOrdinaryMathSwitchAndInvalidHookFail() throws {
        for input in [#"$\mathversion{bold}a$"#, #"$\let\@nomath\relax\mathversion{bold}x$"#,
                      #"\mathversion{unknown}$a$"#, #"\let\every@math@size\relax $x$"#] {
            XCTAssertThrowsError(try compile(input), input)
        }
    }
}
