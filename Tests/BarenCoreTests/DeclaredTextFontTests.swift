import XCTest
@testable import BarenCore

final class DeclaredTextFontTests: XCTestCase {
    private func compile(_ preamble: String, _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"\documentclass{baren}\pagestyle{empty}"# + preamble + #"""
        \begin{document}
        \def\probe#1{\setbox0=\hbox{#1}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testTextscStartsEvenAnEmptySubtitleLineAndRestoresTheOuterFont() throws {
        // Measured with LaTeX and pdfLaTeX. The subtitle follows a rule
        // in vertical mode and the line break belongs to the outer center.
        for (argument, extra, height) in [("", "", 1_769_472), (#"\under"#, "", 1_769_472),
                                         ("", "[3pt]", 1_966_080), ("One", "", 2_228_220)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\makeatletter
            \DeclareFontFamily{T1}{ppl}{}
            \DeclareFontShape{T1}{ppl}{m}{n}{<->pplr8t}{}
            \DeclareFontShape{T1}{ppl}{m}{sc}{<->pplrc8t}{}
            \renewcommand{\encodingdefault}{T1}\renewcommand{\rmdefault}{ppl}
            \def\under{}
            \begin{document}
            \setbox8=\vbox{\hsize=125pt \parindent=0pt \centering
              \hrule height 2pt\vskip 6pt
              \textsc{\#(argument)}\ifhmode\typeout{TP:horizontal}\fi\\\#(extra)
              \vskip 7pt\noindent After.\par}
            \typeout{TP:title=\number\wd8/\number\ht8/\number\dp8}
            \box8\typeout{TP:after=\fontname\font}
            \end{document}
            """#
            for mode in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: [
                    "main.tex": source,
                    "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
                ], fontProfile: .computerModern, engineProfile: mode)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("TP:") }, [
                    "TP:horizontal", "TP:title=8192000/\(height)/14088", "TP:after=pplr8t"
                ])
                let runs = doc.pages.flatMap(\.runs)
                XCTAssertEqual(runs.filter { $0.texFont == "pplrc8t" }.map(\.text).joined(),
                               argument == "One" ? "One" : "")
                XCTAssertEqual(runs.last?.texFont, "pplr8t")
            }
        }
    }

    func testSmallCapsRespectMathTextSizingAndProtectedContentsWrites() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for ams in [false, true] {
            let source = #"""
            \documentclass{article}\pagestyle{empty}\makeatletter
            \DeclareFontFamily{T1}{ppl}{}
            \DeclareFontShape{T1}{ppl}{m}{n}{<->pplr8t}{}
            \DeclareFontShape{T1}{ppl}{m}{sc}{<->pplrc8t}{}
            \renewcommand{\encodingdefault}{T1}\renewcommand{\rmdefault}{ppl}
            \#(ams ? #"\usepackage{amstext}"# : "")
            \begin{document}
            $\textsc{a}^{\textsc{b}}$\addcontentsline{toc}{section}{\textsc{Notes}}\par
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            let out = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: .dvi)
            let glyphs = out.document.pages.flatMap(\.runs)
            XCTAssertEqual(glyphs.map(\.texFont), ["pplrc8t", "pplrc8t"])
            XCTAssertEqual(glyphs.map(\.sizeSP), [655_360, ams ? 458_752 : 655_360])
            XCTAssertEqual(glyphs.map(\.advanceSP), [440_400, ams ? 246_802 : 352_575])
            let aux = try XCTUnwrap(out.auxiliary.files["main.aux"])
            XCTAssertTrue(aux.contains(#"\contentsline {section}{\textsc  {Notes}}{1}{}"#), aux)
        }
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

    func testInlineFontCommandUsesTheLiveCorrectionAtGroupExit() throws {
        // Widths observed in latex and pdflatex with the article class.
        for (setup, command, width) in [
            (#"\let\maybe@ic\relax"#, #"\textit{f}"#, "1402471"),
            (#"\let\maybe@ic\@empty"#, #"\textit{f}"#, "1402471"),
            (#"\def\maybe@ic{}"#, #"\textit{f}"#, "1402471"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{f}"#, "1315090"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{\kern0pt}"#, "1114114"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{}"#, "1201495"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{ }"#, "1435966"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{\nocorr}"#, "1048578"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{\nocorr f}"#, "1249554"),
            (#"\def\maybe@ic{\kern1pt}"#, #"\textit{f\nocorr}"#, "1468007"),
            ("", #"\textit{f}"#, "1541371"),
            ("", #"f\textit{\nocorr}"#, "1452718"),
            ("", #"\textit{a\nocorr f}"#, "1737431"),
            ("", #"\textit{x\textup{ \nocorr y}}"#, "2078948"),
            ("", #"\textit{{a\nocorr}f}"#, "1876331"),
            ("", #"\textit{f\global\let\maybe@ic\relax}"#, "1402471"),
            (#"\let\maybe@ic\relax"#, #"\textbf{\gdef\maybe@ic{\kern2pt}f}"#, "1344399")
        ] {
            let doc = try compile(#"\makeatletter"#, setup +
                #"\setbox8=\hbox{A\#(command) X}\typeout{PFX:\number\wd8}\box8"#)
            XCTAssertEqual(doc.messages, ["PFX:" + width], setup + command)
        }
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
