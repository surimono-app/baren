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

    func testDeclarationRejectsParameterAndLateDefinition() throws {
        XCTAssertThrowsError(try compile("p", declarations: #"\DeclareOldFontCommand{\bad}{#1}{\mathrm}"#))
        XCTAssertThrowsError(try compile(#"\DeclareOldFontCommand{\late}{\bfseries}{\mathbf}"#))
    }
}
