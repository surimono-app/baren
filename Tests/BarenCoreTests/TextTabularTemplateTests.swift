import XCTest
@testable import BarenCore

final class TextTabularTemplateTests: XCTestCase {
    private func compile(_ source: String, profile: BarenEngineProfile = .standard) throws -> PageDocument {
        let document = #"""
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \baselineskip=12pt\lineskip=1pt\lineskiplimit=0pt
        \setbox\strutbox=\hbox{\vrule height.7\baselineskip depth.3\baselineskip width0pt}
        \#(source)
        \end{document}
        """#
        let cls = #"\arraycolsep=5pt\tabcolsep=6pt\arrayrulewidth=.4pt\doublerulesep=2pt"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": document, "probe.cls": cls],
                                 fontProfile: .computerModern, engineProfile: profile)
    }

    func testTextBoxUsesRealMathShiftAndKeepsTextCells() throws {
        let source = #"""
        \makeatletter
        \let\baseentry\@tabarray
        \def\@tabarray{\ifmmode\typeout{MATH}\else\typeout{TEXT}\fi\baseentry}
        \makeatother
        \everymath{\ifmmode\typeout{SHIFT}\fi}
        \setbox0=\hbox{\begin{tabular}{rl}1&\ifmmode X\else Y\fi\\2&B\end{tabular}}
        \typeout{\number\wd0/\number\ht0/\number\dp0}
        \noindent\box0
        """#
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let document = try compile(source, profile: profile)
            let runs = document.pages.flatMap(\.runs)
            XCTAssertEqual(document.messages, ["SHIFT", "MATH", "2392068/950272/622592"])
            XCTAssertEqual(runs.map(\.text).joined(), "1Y2B")
            XCTAssertTrue(runs.allSatisfy { $0.role == "body" })
        }
    }

    func testTableCellsKeepTheirOwnSpacingWithOuterFontAdjustment() throws {
        for alignment in ["[t]", "", "[b]"] {
            let doc = try compile(#"""
            \font\F=cmr10 \F\pdffontexpand\F 20 20 1 autoexpand\relax
            \efcode\F65=1000 \pdfadjustspacing=2 \pdfprotrudechars=2
            \lpcode\F65=40 \rpcode\F65=60
            \noindent X\par
            \noindent\begin{tabular}\#(alignment){lr}A&A\\B&A\end{tabular}\par
            """#, profile: .dvi)
            let runs = doc.pages.flatMap(\.runs)
            XCTAssertEqual(runs.map(\.text).joined(), "XAABA", alignment)
            let left = try XCTUnwrap(runs.first).xSP
            // The kernel adds 1sp after the 6pt column padding.
            XCTAssertEqual(runs.dropFirst().map { $0.xSP - left },
                           [393_217, 1_671_171, 393_217, 1_671_171], alignment)
            XCTAssertTrue(runs.allSatisfy { $0.horizontalPermille == nil }, alignment)
        }
    }

    func testSpanAndPartialRuleUseRealColumnWidths() throws {
        let document = try compile(#"""
        \setbox0=\hbox{\begin{tabular}{|lc|r|}\hline
        \multicolumn{2}{|c|}{North coast}&77\\\cline{2-3} A&B&7\\\hline\end{tabular}}
        \typeout{\number\wd0/\number\ht0/\number\dp0}
        \noindent\box0
        """#)
        XCTAssertEqual(document.messages, ["5601518/976486/648806"])
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "Northcoast77AB7")
    }

    func testNestedTableInParagraphAndCellScope() throws {
        let document = try compile(#"""
        \def\word{B}
        \noindent\begin{tabular}{l|p{91pt}}A&\begin{tabular}[t]{@{}lr@{}}
        \def\word{X}\word&\word\\Y&Z\end{tabular}\\C&\word\end{tabular}D
        """#)
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AXBYZCBD")
        XCTAssertEqual(runs.first?.ySP, runs.first { $0.text == "X" }?.ySP)
        let first = try XCTUnwrap(runs.first)
        let last = try XCTUnwrap(runs.last)
        XCTAssertEqual(last.ySP - first.ySP, 792_988)
    }

    func testStarWidthAndDeferredWritesBelongToTheStoredBox() throws {
        let document = try compile(#"""
        \setbox0=\hbox{\begin{tabular*}{170pt}{@{\extracolsep{\fill}}lrr}
        Bus\write16{held/\thepage}&A&B\\Train&C&D\end{tabular*}}
        \typeout{\number\wd0/\number\ht0/\number\dp0}
        \noindent\copy0\newpage\noindent\box0
        """#)
        XCTAssertEqual(document.messages, ["11141120/950272/622592", "held/1", "held/2"])
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["BusABTrainCD", "BusABTrainCD"])
    }

    func testKernelCommandsAreInstalledForTheSelectedClassOnly() throws {
        let observe = #"""
        \makeatletter
        \ifdefined\cline D\else U\fi
        \ifdefined\@tabarray D\else U\fi
        \ifdefined\extracolsep D\else U\fi
        \ifcsname tabular*\endcsname D\else U\fi
        """#
        let source = #"""
        \ifdefined\cline\errmessage{Unexpected pre-class definition}\fi
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \#(observe)
        \end{document}
        """#
        let variants: [(String, BarenEngineProfile, BarenFontProfile, String)] = [
            ("probe", .standard, .computerModern, "DDDD"), ("baren", .standard, .computerModern, "UUUU"),
            ("probe", .pTeX, .computerModern, "UUUU"), ("probe", .upTeX, .computerModern, "UUUU"),
            ("probe", .standard, .bundled, "UUUU")
        ]
        for (name, profile, font, expected) in variants {
            let input = source.replacingOccurrences(of: "{probe}", with: "{\(name)}")
            let files = ["main.tex": input, "probe.cls": ""]
            let document = try Baren.compile(entry: "main.tex", files: files, fontProfile: font, engineProfile: profile)
            XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), expected)
        }
    }

    func testEarlyCsnameLookupDoesNotMaskTheActualTemplate() throws {
        let template = #"""
        \expandafter\ifx\csname @tabarray\endcsname\relax\fi
        \expandafter\ifx\csname tabular*\endcsname\relax\fi
        \expandafter\ifx\csname endtabular*\endcsname\relax\fi
        \documentclass{probe}\pagestyle{empty}
        \begin{document}
        \noindent\begin{tabular*}{135pt}{l@{\extracolsep{\fill}}r}A&B\\\cline{1-1}C&D\end{tabular*}
        \end{document}
        """#
        let lookup = #"\expandafter\ifx\csname cline\endcsname\relax\fi"#
        for (prefix, text, lines) in [(lookup, "ABCD", 1), (#"\let\cline\relax"#, "AB1-1CD", 0)] {
            let files = ["main.tex": prefix + "\n" + template, "probe.cls": #"\arrayrulewidth=.4pt\tabcolsep=6pt"#]
            let document = try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
            XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), text)
            XCTAssertEqual(document.pages.flatMap(\.rules).count, lines)
        }
    }

    func testPreClassDefinitionsAndRunningHeadRemainLive() throws {
        let input = #"""
        \def\cline#1{\typeout{USER=#1}}
        \documentclass{probe}\makeatletter
        \def\ps@tablehead{\def\@oddhead{\hfil\begin{tabular}{ll}A&B\\C&\thepage\end{tabular}\hfil}%
          \let\@evenhead\@oddhead\let\@evenfoot\@empty\let\@oddfoot\@empty}
        \pagestyle{tablehead}
        \begin{document}
        \cline{test}Y\newpage Z
        \end{document}
        """#
        let cls = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
        \arraycolsep=5pt\tabcolsep=6pt\arrayrulewidth=.4pt\doublerulesep=2pt
        """#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": cls],
                                         fontProfile: .computerModern)
        XCTAssertEqual(document.messages, ["USER=test"])
        XCTAssertEqual(document.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                       ["ABC1", "ABC2"])
    }

    func testRejectExtraColumnsAndExtraMaterialInTheMathWrapper() throws {
        for (source, expected) in [
            (#"\begin{tabular}{lc}X&\multicolumn{2}{c}{Y}\end{tabular}"#, "Extra alignment tab"),
            (#"\begin{tabular}{lr}X&Y\\\cline{1-3}A&B\end{tabular}"#, "Extra alignment tab"),
            (#"\everymath{x}\begin{tabular}{c}Y\end{tabular}"#, "Extra math material"),
            (#"\everymath{\label{wrap}}\begin{tabular}{c}Y\end{tabular}"#, "Extra math material"),
            (#"\everymath{\write16{held}}\begin{tabular}{c}Y\end{tabular}"#, "Extra math material"),
            (#"\begin{tabular}{ll}A&\hline B\end{tabular}"#, "noalign")
        ] {
            XCTAssertThrowsError(try compile(source)) { error in
                XCTAssertTrue(String(describing: error).contains(expected), String(describing: error))
            }
        }
    }
}
