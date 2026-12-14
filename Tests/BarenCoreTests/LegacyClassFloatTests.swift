import XCTest
@testable import BarenCore

final class LegacyClassFloatTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\documentclass{floatprobe}\pagestyle{empty}\makeatletter\begin{document}"# +
                body + #"\end{document}"#,
            "floatprobe.cls": #"""
            \ProvidesClass{floatprobe}
            \textwidth=200pt\textheight=300pt\onecolumn
            \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{htbp}\def\ext@figure{lof}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \newenvironment{figure*}{\@dblfloat{figure}}{\end@dblfloat}
            """#
        ], fontProfile: .computerModern)
    }

    func testNoBreakIsRestoredOnceWhenClassResetSeesAnActiveFlag() throws {
        let doc = try compile(#"""
        \@nobreaktrue
        {\@setnobreak\if@nobreak X\else A\fi
         \@setnobreak\outer@nobreak\if@nobreak B\else Y\fi}%
        \if@nobreak C\else Z\fi\@nobreakfalse
        \outer@nobreak\if@nobreak X\else D\fi
        """#)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "ABCD")
    }

    func testResetInsideFloatDoesNotDiscardTheSavedActionOrLeakIt() throws {
        let doc = try compile(#"""
        \def\@floatboxreset{\reset@font\def\outer@nobreak{\wrongAction}\@setnobreak\@setminipage}%
        \begin{figure}[h]A\def\outer@nobreak{\hbox{B}}\end{figure}%
        \outer@nobreak C
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "ABC")
    }

    func testFloatResetKeepsTheOuterFlagButClearsTheInside() throws {
        for kind in ["figure", "figure*"] {
            let columns = kind == "figure*" ? #"\twocolumn"# : ""
            let doc = try compile(columns + #"""
            \def\@floatboxreset{\normalfont\@setnobreak\@setminipage}%
            \@nobreaktrue
            \begin{\#(kind)}[t]\if@nobreak\unexpectedFlag\fi A\end{\#(kind)}%
            \if@nobreak\else\lostFlag\fi
            \ifx\outer@nobreak\@empty\else\leakedAction\fi
            \@nobreakfalse B
            """#)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).sorted(), ["A", "B"])
        }
    }

    func testEndingActionCanStartAnInnerParagraph() throws {
        let doc = try compile(#"""
        \begin{figure}[h]A\def\outer@nobreak{\baselineskip=11pt\noindent B}\end{figure}C
        """#)
        let runs = doc.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "ABC")
        XCTAssertEqual(try XCTUnwrap(runs.first { $0.text == "B" }).ySP - XCTUnwrap(runs.first).ySP, 11 * 65536)
    }

    func testUnknownResetActionCannotBeLostAtTheEndOfTheBox() throws {
        XCTAssertThrowsError(try compile(#"""
        \begin{figure}[h]A\def\outer@nobreak{\notSupported}\end{figure}X
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("notSupported"), "\(error)")
        }
    }
}
