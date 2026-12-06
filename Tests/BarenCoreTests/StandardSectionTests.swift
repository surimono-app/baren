import Foundation
import XCTest
@testable import BarenCore

final class StandardSectionTests: XCTestCase {
    private func compile(_ preamble: String = "", _ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": "\\documentclass{spec}\n" + preamble + "\n\\begin{document}\n" + body + "\n\\end{document}",
            "spec.cls": #"""
            \ProvidesClass{spec}
            \newcounter{sec}
            \setcounter{secnumdepth}{1}
            \def\s{\@startsection{sec}{1}{0pt}{-2pt}{4pt}{\bfseries}}
            """#
        ])
    }

    func testSectionDispatchAcceptsGroupedActionsAndLeavesStarredInputToTheClass() throws {
        let source = #"""
        \makeatletter
        \def\numbered[#1]#2{\typeout{short=#1, long=#2}}
        \def\starred#1/#2;{\typeout{star=#1/#2}}
        \def\custom{\secdef{\typeout{numbered}\numbered}{\typeout{plain}\starred}}
        \makeatother
        """#
        let result = try compile(source, #"\custom[Small]{Full}\custom{Long]}\custom*alpha/beta;X"#)
        XCTAssertEqual(result.messages, ["numbered","short=Small, long=Full",
                                         "numbered","short=Long], long=Long]","plain","star=alpha/beta"])
    }

    func testNFSSRestoresInputCategoriesAfterReadingFontDeclarations() throws {
        let result = try compile(#"""
        \makeatletter
        \begingroup
        \catcode42=13\relax\nfss@catcodes
        \typeout{NFSS=\the\catcode32/\the\catcode9/\the\catcode13/\the\catcode42}
        \DeclareErrorFont{OT1}{cmr}{m}{n}{11}
        \endgroup
        \typeout{restored=\the\catcode32, fallback=\default@family/\default@series/\default@shape}
        \makeatother
        """#, "A")
        XCTAssertEqual(result.messages, ["NFSS=9/9/9/12","restored=10, fallback=cmr/m/n"])
    }

    func testNestedEnvironmentArgumentsAndClosingGroup() throws {
        let doc = try compile(#"""
          \makeatletter
          \newenvironment{note}[2][Default]{\def\nm{#2}\typeout{begin #1/\nm/\@currenvir}}{\typeout{end \nm/\@currenvir}}
          \makeatother
          """#, #"""
          \begin{note}{A}X\begin{note}[Nested]{B}Y\end{note}Z\end{note}
          """#)
        XCTAssertEqual(doc.messages, ["begin Default/A/note","begin Nested/B/note","end B/note","end A/note"])
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "XYZ")
        XCTAssertThrowsError(try compile(#"\newenvironment{x}{}{}"#, #"\begin{x}X\end{y}"#))
        XCTAssertThrowsError(try compile(#"\newenvironment{x}{}{}"#, #"\begin{x}X"#))
    }

    func testWrapperClosesItsInnerEnvironmentBeforeCheckingItsOwnName() throws {
        let setup = #"""
        \makeatletter
        \newenvironment{panel}{\@checkend{panel}\def\local{P}}{\typeout{inner/\@currenvir/\local}}
        \newenvironment{drawer}{\def\local{D}\begin{panel}}{\end{panel}\typeout{outer/\@currenvir/\local}}
        \makeatother
        """#
        let document = try compile(setup, #"\begin{drawer}A\end{drawer}B"#)
        XCTAssertEqual(document.messages, ["inner/panel/P", "outer/drawer/D"])
        XCTAssertEqual(document.pages[0].runs.map(\.text).joined(), "AB")
        XCTAssertThrowsError(try compile(setup, #"\begin{drawer}X\end{missing}"#))
    }

    func testTextLineBreakRetainsParagraphIndentAndAddsSpaceAfterItsOwnLine() throws {
        let doc = try compile(#"\parindent=8pt\parskip=17pt"#, #"A\\[3pt]B\newline C"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["A","B","C"])
        XCTAssertEqual(runs[0].xSP - runs[1].xSP, 8 * 65_536)
        XCTAssertEqual(runs[1].xSP, runs[2].xSP)
        XCTAssertEqual(runs[1].ySP - runs[0].ySP, runs[2].ySP - runs[1].ySP + 3 * 65_536)
        XCTAssertThrowsError(try compile("", #"\\X"#))
    }

    func testRenewEnvironmentAndUnusedOptionalClosingDefinitions() throws {
        let doc = try compile(#"\newenvironment{note}{A}{B}\renewenvironment*{note}[1]{[#1]}{!}"#,
                              #"\begin{note}{Z}\end{note}"#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "[Z]!")
        XCTAssertThrowsError(try compile(#"\renewenvironment{missing}{}{}"#, "X"))
    }

    func testMathCharacterAndCountAliasesShareQuantitySemantics() throws {
        let doc = try compile(#"""
        \makeatletter
        \mathchardef\largecode=10000 \chardef\A=65 \mathchardef\B=65
        \count193=44 \advance\@lowpenalty by 3
        \typeout{\the\@lowpenalty/\the\count193/\the\largecode/\the\@M}
        \ifx\A\B\typeout{wrong}\else\typeout{different}\fi
        \ifx\largecode\@M\typeout{same}\fi
        \makeatother
        """#, "X")
        XCTAssertEqual(doc.messages, ["47/47/10000/10000", "different", "same"])
        XCTAssertThrowsError(try compile(#"\mathchardef\bad=32768"#, "X"))
    }

    func testFixedFacesInsideAWordRestoreSelectionAndAdvance() throws {
        let doc = try compile("", #"I{\bfseries MM}I"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["I","MM","I"])
        XCTAssertEqual(runs.map(\.fontFace), [nil, .bold, nil])
        let bold = try EngineJob.boldFontMetrics.get()
        let advance = try XCTUnwrap(bold.width(of: 77, at: 655360))
        XCTAssertEqual(runs[1].advanceSP, 2 * advance)
        XCTAssertEqual(runs[1].glyphOffsetsSP, [0, advance])
        XCTAssertEqual(runs[2].xSP, runs[1].xSP + runs[1].advanceSP)
    }

    func testSectionNumbersStylesOptionalTitleAndFollowingParagraph() throws {
        let doc = try compile(#"\parindent=10pt"#, #"\s[Short]{Long}Body.\s*{Other}More.\s{Last}End."#)
        let headings = doc.pages.flatMap(\.runs).filter { $0.role == "heading" }
        XCTAssertEqual(headings.map(\.text), ["1","Long","Other","2","Last"])
        XCTAssertTrue(headings.allSatisfy { $0.fontFace == .bold })
        let body = try XCTUnwrap(doc.pages[0].runs.first { $0.text == "Body." })
        XCTAssertEqual(body.xSP, headings[0].xSP)
        XCTAssertNil(body.fontFace)
    }
    func testDisplayedHeadingAndItsLabelMoveWithTheFollowingParagraph() throws {
        let preamble = #"\textwidth=70pt\textheight=54pt \parskip=0pt\parindent=0pt"#
        for label in ["", #"\label{sec}"#] {
            let document = try compile(preamble, #"Z\par Z\par \s{Mark}"# + label +
                "First paragraph follows the heading and comes before the end.")
            XCTAssertEqual(document.pages.count, 3)
            let first = document.pages[0], second = document.pages[1]
            XCTAssertFalse(first.runs.contains { $0.role == "heading" })
            XCTAssertTrue(second.runs.contains { $0.role == "heading" && $0.text == "Mark" })
            XCTAssertTrue(second.runs.contains { $0.text == "First" })
            XCTAssertEqual(second.anchors.map(\.id), label.isEmpty ? [] : ["sec"])
        }
    }

    func testExplicitPageBreakAfterHeadingRestoresParagraphIndentation() throws {
        let preamble = #"\parindent=15pt"#
        func firstBodyX(_ body: String) throws -> Int64 {
            let doc = try compile(preamble, body)
            return try XCTUnwrap(doc.pages.flatMap(\.runs).first { $0.text == "Body." }).xSP
        }
        let normal = try firstBodyX("Body.")
        let afterHeading = try firstBodyX(#"\s{A}Body."#)
        XCTAssertEqual(normal - afterHeading, 15 * 65_536)
        for pageBreak in [#"\newpage"#, #"\clearpage"#, #"\cleardoublepage"#] {
            XCTAssertEqual(try firstBodyX(#"\s{A}"# + pageBreak + " Body."), normal)
        }
    }

    func testDisplayedHeadingInstallsReplaceableScopedEveryPar() throws {
        let doc = try compile(#"\parindent=15pt\makeatletter"#, #"""
            \s{A}\if@nobreak\typeout{pending}\fi\everypar{X}Body.\par
            \s{B}{\newpage}\if@nobreak\typeout{stale}\fi Next.
            """#)
        XCTAssertEqual(doc.messages, ["pending"])
        let first = try XCTUnwrap(doc.pages[0].runs.first { $0.text.contains("Body.") })
        let next = try XCTUnwrap(doc.pages[1].runs.first { $0.text.contains("Next.") })
        XCTAssertEqual(first.xSP, next.xSP)
        XCTAssertTrue(doc.pages[0].runs.map(\.text).joined().contains("XBody."))
    }

    func testRunInHeadingSurvivesSpaceAfterAssignmentAndFlushesAtPageEnd() throws {
        let doc = try compile(#"""
            \makeatletter\def\r{\@startsection{sec}{1}{0pt}{2pt}{-4pt}{\bfseries}}
            \let\secmark\@gobble\makeatother
            """#, #"""
            \r{First}\setcounter{sec}{5} Body.\par\r*{Second}\newpage
            Tail.\par\r*{Third}
            """#)
        XCTAssertEqual(doc.pages.count, 2)
        let text = doc.pages.map { $0.runs.map(\.text).joined() }
        XCTAssertTrue(text[0].contains("1FirstBody."))
        XCTAssertTrue(text[0].contains("Second"))
        XCTAssertTrue(text[1].contains("Tail."))
        XCTAssertTrue(text[1].contains("Third"))
    }

    func testCenterAndInlineTabularUseRealStrutAndRestoreBodyAlignment() throws {
        let doc = try compile(#"\makeatletter\tabcolsep=6pt\makeatother"#,
            #"\begin{center}\begin{tabular}[t]{c}Two words\end{tabular}\end{center}Body"#)
        let runs = doc.pages[0].runs
        XCTAssertEqual(runs.map(\.text), ["Two", "words", "Body"])
        XCTAssertEqual(runs[0].ySP, runs[1].ySP)
        XCTAssertGreaterThan(runs[0].xSP, runs[2].xSP)
        XCTAssertGreaterThan(runs[2].ySP, runs[1].ySP)
        XCTAssertThrowsError(try compile("", #"\begin{tabular}[t]{cc}X&Y&Z\end{tabular}"#))
        let cell = try compile("", #"\begin{tabular}[t]{c}X\par Y\end{tabular}"#)
        XCTAssertEqual(cell.pages[0].runs.map(\.text).joined(), "XY")
    }

    func testPrintedFontSelectionShipsOnlyTheDocumentFaces() throws {
        let plain = try Baren.html(compile("", "A"))
        let bold = try Baren.html(compile("", #"{\bfseries A}"#))
        let slanted = try Baren.html(compile("", #"{\slshape A}"#))
        XCTAssertFalse(plain.contains("font/ttf;base64,"))
        XCTAssertTrue(bold.contains("font-weight:700;src:url(data:font/ttf;base64,"))
        XCTAssertFalse(bold.contains("font-style:oblique;src:url(data:font/ttf;base64,"))
        XCTAssertTrue(slanted.contains("font-style:oblique;src:url(data:font/ttf;base64,"))
        XCTAssertFalse(slanted.contains("font-weight:700;src:url(data:font/ttf;base64,"))
    }

    func testPlainAndEmptyStylesSuppressMarkArgumentsAndRestoreOnGroupExit() throws {
        let result = try compile(#"""
            \makeatletter\def\@mkboth#1#2{\typeout{mark #1/#2}}
            """#, #"""
            {\pagestyle{plain}\@mkboth{\undefinedA}{\undefinedB}}
            \@mkboth{A}{B}
            {\pagestyle{empty}\@mkboth{\undefinedA}{\undefinedB}}
            \thispagestyle{plain}\@mkboth{C}{D}X
            """#)
        XCTAssertEqual(result.messages, ["mark A/B", "mark C/D"])
    }

}
