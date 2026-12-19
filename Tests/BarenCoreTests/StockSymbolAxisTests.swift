import XCTest
@testable import BarenCore

final class StockSymbolAxisTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> CompilationOutput {
        let source = #"\documentclass{probe}\DeclareMathSizes{10}{10}{7}{5}\pagestyle{empty}"#
            + preamble + #"\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(
            entry: "main.tex",
            files: ["main.tex": source,
                    "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#],
            fontProfile: .computerModern, engineProfile: .dvi
        )
    }

    func testReadsThreeExistingSymbolAxesInScaledPoints() throws {
        let output = try compile(#"""
        $\typeout{AX:\number\fontdimen22\textfont2/\number\fontdimen22\scriptfont2/\number\fontdimen22\scriptscriptfont2}x$
        """#)
        XCTAssertEqual(output.document.messages, ["AX:163840/114688/81920"])
        XCTAssertEqual(output.document.pages.flatMap(\.runs).map(\.text).joined(), "x")
    }

    func testSavedMathIdentifiersExposeTheOriginalFontDimensions() throws {
        let output = try compile(#"""
        $x$\edef\letters{\the\textfont1}
        \expandafter\let\expandafter\symbols\the\scriptfont2
        \edef\extensionfont{\the\scriptscriptfont3}
        \typeout{Q:\number\fontdimen6\letters/\number\fontdimen6\symbols/\number\fontdimen6\extensionfont}
        \typeout{X:\number\fontdimen5\letters/\number\fontdimen5\symbols/\number\fontdimen5\extensionfont}
        \fontsize{12}{14}\selectfont $x$
        \typeout{AFTER:\number\fontdimen6\textfont1/\number\fontdimen6\letters}
        """#)
        XCTAssertEqual(output.document.messages, [
            "Q:655361/537033/655361", "X:282168/197518/282168", "AFTER:770040/655361"
        ])
    }

    func testSavedMathMetricsDoNotEnableTextOrFontAssignments() throws {
        for operation in [#"{\letters A}"#, #"\fontdimen2\letters=5pt"#] {
            XCTAssertThrowsError(try compile(#"$x$\edef\letters{\the\textfont1}"# + operation)) { error in
                XCTAssertTrue(String(describing: error).contains("cmmi10"), "\(operation) — \(error)")
            }
        }
    }

    func testSavedPhysicalAxisDoesNotFollowAReinstalledRegister() throws {
        let output = try compile(#"""
        $x$\edef\oldaxisfont{\the\textfont2}
        \fontsize{12pt}{14pt}\selectfont
        \typeout{BEFORE:\number\fontdimen22\textfont2}
        $x$\typeout{AFTER:\number\fontdimen22\textfont2/\number\fontdimen22\oldaxisfont}
        """#, preamble: #"\DeclareMathSizes{12}{12}{8}{6}"#)
        XCTAssertEqual(output.document.messages, ["BEFORE:163840", "AFTER:196608/163840"])
    }

    func testUsesTheResolvedPhysicalSizeRatherThanTheNominalScriptSize() throws {
        let output = try compile(#"$x$\typeout{S:\number\fontdimen22\scriptfont2}"#, preamble: #"""
        \DeclareFontFamily{OMS}{cmsy}{}
        \DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<7>s*[1.5]cmsy7<10>cmsy10}{}
        """#)
        XCTAssertEqual(output.document.messages, ["S:172032"])
    }

    func testHooksObserveInstalledAxesAcrossNestedMathRestoration() throws {
        let output = try compile(#"$a+\hbox{\fontsize{12pt}{14pt}\selectfont $x$}b$"#, preamble: #"""
        \DeclareMathSizes{12}{12}{8}{6}
        \makeatletter\every@math@size{\typeout{HOOK:\number\fontdimen22\textfont2}}\makeatother
        """#)
        XCTAssertEqual(output.document.messages, ["HOOK:163840", "HOOK:196608", "HOOK:163840"])
    }

    func testDisabledSetupDoesNotManufactureMathRegistersDuringInspection() throws {
        let body = #"\makeatletter\let\check@mathfonts\relax\makeatother$\typeout{N:\number\fontdimen22\textfont2}x$"#
        XCTAssertThrowsError(try compile(body)) {
            XCTAssertTrue(String(describing: $0).contains("Fontdimen 22 requires an installed symbol font"))
        }
    }

    func testNullOrShortFontDoesNotGetTheStockFallbackAxis() throws {
        for body in [#"\typeout{A:\number\fontdimen22\textfont2}x"#,
                     #"$x$\typeout{B:\number\fontdimen22\textfont0}"#,
                     #"$x$\typeout{C:\number\fontdimen22\textfont3}"#] {
            XCTAssertThrowsError(try compile(body)) {
                XCTAssertTrue(String(describing: $0).contains("Fontdimen 22 requires"))
            }
        }
    }

    func testBadSymbolSelectorCannotGetAnAxisFromItsRole() throws {
        let read = #"$\typeout{A:\number\fontdimen22\scriptfont2}x$"#
        let known = #"\DeclareFontFamily{OMS}{cmsy}{}\DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<7>cmr10<10>cmsy10}{}"#
        XCTAssertThrowsError(try compile(read, preamble: known)) {
            XCTAssertTrue(String(describing: $0).contains("Fontdimen 22 requires stock CMSY metrics"))
        }
        let missing = #"\DeclareFontFamily{OMS}{cmsy}{}\DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<7>barensymbolmissing7<10>cmsy10}{}"#
        XCTAssertThrowsError(try compile(read, preamble: missing)) {
            XCTAssertTrue(String(describing: $0).contains("barensymbolmissing7"))
            XCTAssertFalse(String(describing: $0).contains("Insufficient symbol fonts"))
        }
    }

    func testRefusingANewlyLoadedShortFaceDoesNotCreateAnAxis() throws {
        let source = #"""
        \documentclass{probe}\DeclareMathSizes{10}{10}{7}{5}\pagestyle{empty}
        \DeclareFontFamily{OMS}{cmsy}{}
        \DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<7>cmr10<10>cmsy10}{}
        \begin{document}$\typeout{NOAX:\number\fontdimen22\scriptfont2}x$\end{document}
        """#
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ]), fontProfile: .computerModern, engineProfile: .dvi)
        let shortFace = FontInstance(name: "cmr10", size: 7 * 65_536)
        XCTAssertNil(try MathFont.declaredMetrics(named: shortFace.name).mathParameter(22, at: shortFace.size))

        // TeX can zero-extend a short TFM when this is the most recently loaded
        // physical font. This read-only subset deliberately refuses that case.
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Fontdimen 22 requires stock CMSY metrics"))
        }
        XCTAssertFalse(job.fontParameters.values.contains { $0.keys.contains(22) })
        XCTAssertNil(try MathFont.declaredMetrics(named: shortFace.name).mathParameter(22, at: shortFace.size))
    }

    func testReadsDoNotEnableAxisWritesOrExecuteShapePrograms() throws {
        XCTAssertThrowsError(try compile(#"$x$ {\fontdimen22\textfont2=3pt}$x$"#)) {
            XCTAssertTrue(String(describing: $0).contains("Only interword space font parameters can be assigned"))
        }
        let setup = #"""
        \DeclareFontFamily{OMS}{cmsy}{}
        \DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<7>cmsy7<10>cmsy10}{\fontdimen22\font=3pt}
        """#
        XCTAssertThrowsError(try compile("$x$", preamble: setup)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported NFSS font shape adjustment: OMS/cmsy/m/n"))
        }
    }
}
