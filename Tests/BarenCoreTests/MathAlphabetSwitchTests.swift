import XCTest
@testable import BarenCore

final class MathAlphabetSwitchTests: XCTestCase {
    private func compile(_ body: String, declarations: String = "") throws -> CompilationOutput {
        let macros = #"""
        \makeatletter
        \DeclareOldFontCommand{\old}{\normalfont\bfseries}{\mathbf}
        \DeclareOldFontCommand{\upright}{\normalfont\rmfamily}{\mathrm}
        \let\saved\old
        """#
        let source = #"\documentclass{probe}"# + macros + "\n" + declarations + "\n"
            + #"\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ], fontProfile: .computerModern)
    }

    private func fonts(_ body: String) throws -> [String] {
        try compile(body).document.pages.flatMap { $0.runs.map { $0.texFont ?? "?" } }
    }

    func testSwitchDoesNotConsumeTheNextTokenOrEnclosingBrace() throws {
        let result = try fonts(#"$x{\old}x{\old I}_{n}y {\old AB_2+C}x$"#)
        XCTAssertEqual(result, ["cmmi10", "cmmi10", "cmbx10", "cmmi7", "cmmi10",
                                "cmbx10", "cmbx10", "cmbx7", "cmr10", "cmbx10", "cmmi10"])
    }

    func testNestedSelectionsRestoreOldStyleAndOuterFamilies() throws {
        let result = try fonts(#"$ {\saved A\mathrm{B}C{\upright D}E}F \mathbf X\mathit{y}Z$"#)
        XCTAssertEqual(result, ["cmbx10", "cmr10", "cmbx10", "cmr10", "cmbx10", "cmmi10",
                                "cmbx10", "cmti10", "cmmi10"])
    }

    func testTextAndMathBranchesUseTheCurrentSwitchMeaning() throws {
        let result = try compile(#"""
        {\saved A}B$ {\old X}Y$
        {\def\@fontswitch#1#2{\ifmmode Z\else T\fi}\old$\saved$}
        $\saved W$
        """#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABXYTZW")
        XCTAssertEqual(runs.compactMap(\.texFont), ["cmbx10", "cmr10", "cmbx10", "cmmi10", "cmr10", "cmmi10", "cmbx10"])
    }

    func testOrdinaryMathAlphabetStillTakesOneArgument() throws {
        let result = try fonts(#"$\mathbf{AB}C\mathrm D\mathbf E F$"#)
        XCTAssertEqual(result, ["cmbx10", "cmbx10", "cmmi10", "cmr10", "cmbx10", "cmmi10"])
        for input in [#"$\mathrm$"#, #"$ {\mathbf} $"#] {
            XCTAssertThrowsError(try compile(input), input)
        }
    }

    func testGroupCommandsAreLiveEvenOnFirstSelection() throws {
        let result = try compile(#"""
        \def\math@bgroup{\bgroup\typeout{OPEN}}
        \def\math@egroup#1{\typeout{CLOSE}#1\egroup}
        \noindent $x\mathbf{BC}x\mathcal{A}$
        """#)
        XCTAssertEqual(result.document.messages, ["OPEN", "CLOSE", "OPEN", "CLOSE"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).compactMap(\.texFont),
                       ["cmmi10", "cmbx10", "cmmi10", "cmmi10", "cmsy10"])
    }

    func testOldFontCommandStaysAvailableThroughTheBeginDocumentHook() throws {
        let definition = #"\DeclareOldFontCommand{\trialswitch}{\normalfont\bfseries}{\mathbf}"#
        let body = #"\noindent X{\trialswitch Y}Z $ {\trialswitch AB}x$"#
        let reference = try compile(body, declarations: definition)
        let hooks = [
            #"\AddToHook{begindocument/before}{"# + definition + "}",
            #"\AtBeginDocument{"# + definition + "}",
            #"\AddToHook{begindocument}{\ifdefined\trialswitch\else "# + definition + #"\fi}"#
        ]
        let expected = reference.document.pages.flatMap(\.runs)
        XCTAssertEqual(expected.compactMap(\.texFont), ["cmr10", "cmbx10", "cmr10", "cmbx10", "cmbx10", "cmmi10"])
        for hook in hooks {
            let output = try compile(body, declarations: hook)
            let runs = output.document.pages.flatMap(\.runs)
            XCTAssertEqual(runs.compactMap(\.texFont), expected.compactMap(\.texFont), hook)
            XCTAssertEqual(runs.map(\.xSP), expected.map(\.xSP), hook)
            XCTAssertEqual(runs.map(\.ySP), expected.map(\.ySP), hook)
        }
    }

    func testOldFontDeclarationStillRetiresBeforeBeginDocumentEnd() throws {
        let definition = #"\DeclareOldFontCommand{\trialswitch}{\bfseries}{\mathbf}"#
        let hook = #"\AddToHook{begindocument/end}{"# + definition + "}"
        XCTAssertThrowsError(try compile("X", declarations: hook)) {
            XCTAssertTrue(String(describing: $0).contains("DeclareOldFontCommand can be used only in the preamble"))
        }
        XCTAssertThrowsError(try compile("X", declarations: #"\AtBeginDocument{\DeclareOldFontCommand{\bad}{#1}{\mathbf}}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Undefined parameter in macro definition"), "\($0)")
        }
    }

    func testDeclarationRejectsParameterAndLateDefinition() throws {
        XCTAssertThrowsError(try compile("p", declarations: #"\DeclareOldFontCommand{\bad}{#1}{\mathrm}"#))
        XCTAssertThrowsError(try compile(#"\DeclareOldFontCommand{\late}{\bfseries}{\mathbf}"#))
    }
}
