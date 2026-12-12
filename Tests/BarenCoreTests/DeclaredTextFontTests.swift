import XCTest
@testable import BarenCore

final class DeclaredTextFontTests: XCTestCase {
    private func compile(_ preamble: String, _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}\pagestyle{empty}"# + preamble + #"""
        \begin{document}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testDeclaredFontHonorsCorrectionSuppressionAndPenaltyNodeOrder() throws {
        let document = try compile(#"\DeclareTextFontCommand\myit{\itshape}"#, #"""
        \probe{a\myit{f}b}\probe{a\myit{f\nocorr}b}
        \probe{a\myit{f\penalty50}b}\probe{a\myit{f\penalty0}b}
        \probe{a\myit{f\hskip2pt}b}\probe{a\myit{f\penalty50\hskip2pt}b}
        """#)
        XCTAssertEqual(document.messages, ["1031647/455111/127431", "892747/455111/127431",
            "1031647/455111/127431", "892747/455111/127431", "1162719/455111/127431", "1162719/455111/127431"])
    }

    func testSavedCommandAndRedefinedCorrectionKeepMacroMeaning() throws {
        let document = try compile(#"\makeatletter\DeclareTextFontCommand\myit{\itshape}"#, #"""
        \let\saved\myit\renewcommand\myit[1]{+#1}
        \probe{a\saved{f}b}{\def\maybe@ic{}\probe{a\saved{f}b}}
        """#)
        XCTAssertEqual(document.messages, ["1031647/455111/127431", "892747/455111/127431"])
    }

    func testStockShapesInMathUseTheDeclaredFontPath() throws {
        let stock = try compile("", #"\probe{$\textup{A}\textit{B}\textsl{C}\emph{D}$E}"#)
        let declared = try compile(#"""
        \DeclareTextFontCommand\myup{\upshape}
        \DeclareTextFontCommand\myit{\itshape}
        \DeclareTextFontCommand\mysl{\slshape}
        \DeclareTextFontCommand\myem{\em}
        """#, #"\probe{$\myup{A}\myit{B}\mysl{C}\myem{D}$E}"#)
        let runs = stock.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["A", "B", "C", "D", "E"])
        XCTAssertEqual(runs.map(\.texFont), ["cmr10", "cmti10", "cmsl10", "cmti10", "cmr10"])
        XCTAssertEqual(runs.map(\.xSP), declared.pages[0].runs.map(\.xSP))
        XCTAssertEqual(stock.messages, declared.messages)
    }

    func testMathShapeUsesCurrentNFSSWrapperAndFaceAtInvocation() throws {
        let document = try compile(#"\makeatletter"#, #"""
        \let\saved\textup \def\textup#1{\mbox{X}}
        {\def\nfss@text#1{\mbox{L#1R}}\def\upshape{U}\probe{$\saved{A}\textup{B}$}}
        \probe{$\saved{C}$}
        """#)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "LUARXC")
    }

    func testMathShapeCannotSilentlyDropAnUnsupportedWrapper() throws {
        XCTAssertThrowsError(try compile(#"\makeatletter"#, #"\def\nfss@text#1{\missingwrapper{#1}}$\textit{A}$"#)) {
            XCTAssertTrue(String(describing: $0).contains("missingwrapper"))
        }
    }

    func testDeclarationRejectsInvalidTargetAndDocumentBody() throws {
        XCTAssertThrowsError(try compile(#"\DeclareTextFontCommand{x}{\itshape}"#, "x"))
        XCTAssertThrowsError(try compile("", #"\DeclareTextFontCommand\late{\itshape}\late{x}"#))
    }

    func testUnpenaltyAfterUnpackingRemovesOnlyOnePenaltyNode() throws {
        let document = try compile(#"\DeclareTextFontCommand\myup{\upshape}"#, #"""
        \noindent{\itshape f\penalty0\myup{x}f}\par
        \setbox1=\hbox{\penalty0}
        \noindent{\itshape f\penalty0\unhbox1\unpenalty\myup{x}f}\par
        """#)
        let runs = document.pages.flatMap(\.runs)
        let xs = runs.filter { $0.text == "x" }
        XCTAssertEqual(xs.count, 2)
        let firstX = try XCTUnwrap(xs.first)
        XCTAssertEqual(xs.map(\.xSP), Array(repeating: firstX.xSP, count: 2))
        XCTAssertEqual(firstX.xSP - (try XCTUnwrap(runs.first)).xSP, 200976)
    }


    func testCharacterAliasesSuppressCorrectionByMeaning() throws {
        let document = try compile(#"\DeclareTextFontCommand\myit{\itshape}"#, #"""
        \let\mycomma=,
        \probe{a\myit{f}\mycomma b}\probe{a\myit{f},b}
        """#)
        XCTAssertEqual(document.messages, ["1074792/455111/127431", "1074792/455111/127431"])
    }

    func testRedefinedSlantHelperIsExecutedAsAMacro() throws {
        let document = try compile(#"\makeatletter\DeclareTextFontCommand\myit{\itshape}"#, #"""
        {\def\sw@slant{\kern10pt}\probe{a\myit{f}b}}
        """#)
        XCTAssertEqual(document.messages, ["1548107/455111/127431"])
    }

    func testPenaltyInsideABoxStaysHiddenUntilTheBoxIsUnpacked() throws {
        let document = try compile("", #"""
        \setbox0=\hbox{A\penalty50}
        \setbox1=\hbox{\box0\typeout{\the\lastpenalty}\unpenalty\global\setbox2=\lastbox}
        \typeout{\the\wd2/\the\wd1}
        \setbox0=\hbox{A\penalty-10000 B}
        \noindent\unhbox0\par
        """#)
        XCTAssertEqual(document.messages, ["0", "7.50002pt/0.0pt"])
        let runs = document.pages.flatMap(\.runs)
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(a.xSP, b.xSP)
        XCTAssertGreaterThan(b.ySP, a.ySP)
    }


    func testUnpenaltyDoesNotCrossAKernAfterUnpacking() throws {
        let document = try compile("", #"""
        \setbox0=\hbox{A\penalty-10000}
        \noindent\unhbox0\kern1pt\unpenalty B\par
        """#)
        let runs = document.pages.flatMap(\.runs)
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(a.xSP, b.xSP)
        XCTAssertGreaterThan(b.ySP, a.ySP)
    }


    func testBeginHookAndSavedDeclarationRetainTheirOriginalMeanings() throws {
        let document = try compile(#"""
        \let\saveddeclare\DeclareTextFontCommand
        \AtBeginDocument{\DeclareTextFontCommand\hookfont{\itshape}}
        """#, #"""
        \probe{a\hookfont{f}b}
        \saveddeclare\latefont{\itshape}\probe{a\latefont{f}b}
        """#)
        XCTAssertEqual(document.messages, ["1031647/455111/127431", "1031647/455111/127431"])
    }

}
