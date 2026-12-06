import XCTest
@testable import BarenCore

final class ConferenceFormatTests: XCTestCase {
    private func compile(_ body: String, classDefinitions: String = "") throws -> CompilationOutput {
        let header = #"""
            \ProvidesClass{paper}
            \textwidth=200pt\textheight=180pt\onecolumn
            \def\normalsize{\fontsize{10pt}{12pt}\selectfont}
            \def\ftype@table{2}\def\fps@table{ht}
            """#
        return try Baren.compileProject(entry: "main.tex", files: [
            "paper.cls": header + "\n" + classDefinitions,
            "main.tex": "\\documentclass{paper}\n\\begin{document}" + body + "\\end{document}"
        ])
    }

    func testCenteredBreakIsLocalAndHonorsExtraSpace() throws {
        let result = try compile(#"""
            \def\\{Outside}
            {\centering A\\ B\\*[5pt]C\par}
            \noindent\\\par
            """#)
        let runs = result.document.pages.flatMap(\.runs)
        let first = try XCTUnwrap(runs.first { $0.text == "A" })
        let second = try XCTUnwrap(runs.first { $0.text == "B" })
        let third = try XCTUnwrap(runs.first { $0.text == "C" })
        XCTAssertEqual(third.ySP - second.ySP, second.ySP - first.ySP + 5 * 65536)
        XCTAssertTrue(runs.map(\.text).joined().contains("Outside"))
        XCTAssertThrowsError(try compile(#"{\centering\\}"#)) { error in
            XCTAssertTrue(String(describing: error).contains("no line here to end"))
        }
    }

    func testClassesCanInspectOriginalFloatTypeTokens() throws {
        let result = try compile(#"\begin{captiontest}X\end{captiontest}"#, classDefinitions: #"""
            \def\typename{table}\def\expected{\typename}
            \newenvironment{captiontest}{\@float{\typename}
                \ifx\expected\@captype\else\errmessage{float type was retokenized}\fi}{\end@float}
            """#)
        XCTAssertTrue(result.document.pages.flatMap(\.runs).contains { $0.text == "X" })
    }

    func testCustomSectionReceivesTitleAndControlsItsOwnCounter() throws {
        let result = try compile(#"""
            \heading[Short]{Long}Body.
            \heading*{Star}Next.
            """#, classDefinitions: #"""
            \def\heading{\@startsection{own}{2}{0pt}{2pt}{-4pt}{}}
            \def\@sect#1#2#3#4#5#6[#7]#8{\def\@svsechd{#7/#8:}\@xsect{#5}}
            \def\@ssect#1#2#3#4#5{\def\@svsechd{#5!}\@xsect{#3}}
            """#)
        let runs = result.document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.filter { $0.role == "heading" }.map(\.text).joined(), "Short/Long:Star!")
        XCTAssertEqual(runs.filter { $0.role == "body" }.map(\.text).joined(), "Body.Next.")
    }
}
