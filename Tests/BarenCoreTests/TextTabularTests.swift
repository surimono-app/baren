import XCTest
@testable import BarenCore

final class TextTabularTests: XCTestCase {
    private func compile(_ content: String) throws -> PageDocument {
        let source = #"\documentclass{baren}\begin{document}\tabcolsep=6pt\fontsize{10}{16}\selectfont"# + content + #"\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testPackedTableDimensionsAgainstDVIReference() throws {
        // Same 10pt OT1, 16pt baseline and 6pt column padding as the original
        // jsarticle reference in Fixtures/uptex-documents/jsarticle-tabular-boxes.
        let doc = try compile(#"""
        \def\measure#1{\setbox0=\hbox{#1}\typeout{\number\wd0,\number\ht0,\number\dp0}}
        \measure{\begin{tabular}[t]{c}X\\VWX\\YZ\end{tabular}}
        \measure{\begin{tabular}[b]{l}X\\VWX\\YZ\end{tabular}}
        \measure{\begin{tabular}{r}X\\VWX\\YZ\end{tabular}}
        \measure{\begin{tabular}[t]{c}X\\[4pt]Y\\[-2pt]Z\\\end{tabular}}
        \measure{\begin{tabular}[b]{c}X\\[-2pt]\end{tabular}}
        \measure{\begin{tabular}[t]{c}\end{tabular}}
        \measure{\begin{tabular}[b]{cl}X&Y\\P&\end{tabular}}
        \measure{\begin{tabular}[b]{lll}X&X\\YY\end{tabular}}
        """#)
        XCTAssertEqual(doc.messages, [
            "2443041,734000,2411728", "2443041,2831152,314576", "2443041,1736704,1409024",
            "1277954,734000,2542800", "1277954,917504,0", "0,0,0",
            "2555908,1782576,314576", "3047429,1782576,314576"
        ])
    }

    func testCellScopeAndForcedRows() throws {
        let doc = try compile(#"""
        \def\name{O}\noindent\begin{tabular}[t]{lr}
        \def\name{I}\bfseries\name&\name\\*[2pt]
        X&Y\tabularnewline Z&Q\end{tabular}\name
        """#)
        let glyphs = try XCTUnwrap(doc.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.text).joined(), "IOXYZQO")
        XCTAssertEqual(glyphs.map(\.texFont), ["cmbx10", "cmr10", "cmr10", "cmr10", "cmr10", "cmr10", "cmr10"])
        XCTAssertEqual(glyphs[2].ySP - glyphs[0].ySP, 18 * 65536)
        XCTAssertEqual(glyphs[4].ySP - glyphs[2].ySP, 16 * 65536)
    }

    func testEmptyCenteredTableUsesMathAxis() throws {
        let doc = try compile(#"""
        \def\measure#1{\setbox0=\hbox{#1}\typeout{\number\wd0,\number\ht0,\number\dp0}}
        \measure{\begin{tabular}{c}\end{tabular}}
        \measure{\begin{tabular}[b]{c}\end{tabular}}
        \measure{\begin{tabular}[t]{c}\end{tabular}}
        \fontsize{12}{15}\selectfont\measure{\begin{tabular}{c}\end{tabular}}
        """#)
        XCTAssertEqual(doc.messages, ["0,163840,0", "0,0,0", "0,0,0", "0,196608,0"])
    }

    func testSpaceAfterTableUnlikeLeadingCellSpaceIsPreserved() throws {
        let doc = try compile(#"\noindent X\begin{tabular}[t]{c} A\end{tabular} Y\par\noindent X\begin{tabular}[t]{c}A\end{tabular}Y"#)
        let glyphs = doc.pages[0].runs.filter { $0.role == "body" }
        XCTAssertEqual(glyphs.map(\.text).joined(), "XAYXAY")
        XCTAssertEqual(glyphs[1].xSP, glyphs[4].xSP)
        XCTAssertEqual(glyphs[2].xSP - glyphs[5].xSP, 218453)
    }

    func testTableLocallyClearsEveryCrAndRestoresIt() throws {
        let doc = try compile(#"\everycr{Z}\begin{tabular}{l}\the\everycr A\\B\end{tabular}$\begin{array}{l}\the\everycr x\end{array}$\the\everycr"#)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role != "folio" && $0.text != "1" }.map(\.text).joined(), "ABxZ")
        XCTAssertThrowsError(try compile(#"\begin{tabular}{l}A\global\everycr{Z}\\B\end{tabular}"#))
    }

    func testDirectTableScopesLocalHooksAndKeepsGlobalAssignments() throws {
        let doc = try compile(#"""
        \everycr{Z}\def\outer{V}\def\reset{\global\def\outer{W}}
        \noindent X\tabular[t]{l}\the\everycr A\reset\endtabular\the\everycr\outer
        """#)
        XCTAssertEqual(doc.pages[0].runs.filter { $0.role == "body" }.map(\.text).joined(), "XAZW")
    }

    func testMalformedTableStopsWithSourceLocation() throws {
        for input in [#"\begin{tabular}{c}X&Y\end{tabular}"#,
                      #"\begin{tabular}{cc}{A&B}\end{tabular}"#,
                      #"\begin{tabular}{c}\begin{tabular}{c}X\end{tabular}\end{tabular}"#] {
            XCTAssertThrowsError(try compile(input)) { error in
                XCTAssertTrue(String(describing: error).contains("main.tex"))
            }
        }
    }

    func testImplicitTableBoxesDiagnoseActiveHooks() throws {
        for (register, hook) in [("everyhbox", #"\global\advance\count0 by 1"#),
                                 ("everyvbox", #"\kern3pt"#), ("everymath", "x")] {
            for table in [#"\begin{tabular}{l}A\\B\end{tabular}"#,
                          #"$\begin{array}{l}A\\B\end{array}$"#] {
                XCTAssertThrowsError(try compile("\\" + register + "{" + hook + "}" + table)) { error in
                    let message = String(describing: error)
                    XCTAssertTrue(message.contains("main.tex"), message)
                    XCTAssertTrue(message.contains("Nonempty \\" + register + " in the implicit boxes"), message)
                }
            }
        }
        let document = try compile(#"{\everyhbox{\typeout{LOCAL}}\setbox0=\hbox{A}}\everyvbox{}\everymath{}\begin{tabular}{l}B\end{tabular}"#)
        XCTAssertEqual(document.messages, ["LOCAL"])
        XCTAssertEqual(document.pages[0].runs.filter { $0.role == "body" }.map(\.text).joined(), "B")
    }
}
