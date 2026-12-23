import Foundation
import XCTest
@testable import BarenCore

final class FontSelectionTests: XCTestCase {
    private func evaluate(_ source: String) throws -> EngineResult {
        try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
    }

    func testFontSelectionMatchesReferenceTrace() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/font-selection")
        let files = try Dictionary(uniqueKeysWithValues: ["main.tex","fontprobe.cls"].map { name in
            (name, try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8))
        })
        let expected = try String(contentsOf: folder.appendingPathComponent("expected.txt"), encoding: .utf8)
            .split(separator: "\n").map(String.init)
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files)
        XCTAssertEqual(result.messages, expected)
    }

    func testLegacyFontsizeAssignmentsWithOrWithoutEqualsPreserveRuns() throws {
        let source = #"\fontsize 12pt A\par\newdimen\measure\measure=9pt\fontsize\measure B\par\fontsize=11pt C\bye"#
        let pages = try Baren.compile(entry: "main.tex", files: ["main.tex": source]).pages
        let body = pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text), ["A","B","C"])
        XCTAssertEqual(body.map(\.sizeSP), [12*65536,9*65536,11*65536])
    }

    // \set@fontsize assigns its size to \@tempdimb before it scans the
    // baseline. The expected lines come from LaTeX 2024-11-01 PL2.
    func testSizeReachesTheScratchRegisterBeforeTheBaseline() throws {
        let result = try evaluate(#"""
        \makeatletter\@tempdimb=77pt \fontsize{10}{\@tempdimb}\typeout{B=\f@baselineskip,D=\the\@tempdimb}
        {\fontsize{13}{15}\selectfont\typeout{F=\the\@tempdimb}}\typeout{R=\the\@tempdimb}
        \@tempdimb=77pt \let\savedB\@tempdimb\let\@tempdimb\@tempdima
        \fontsize{10}{12}\typeout{OLD=\the\savedB,A=\the\@tempdima}
        \fontsize{12}{\ifdim\@tempdimb=\f@size pt 14pt\else 20pt\fi}\typeout{B=\f@baselineskip}
        \let\@tempdimb\parindent\fontsize{9}{11}\typeout{P=\the\parindent}
        """#)
        XCTAssertEqual(result.messages, ["B=10.0pt,D=10.0pt", "F=13.0pt", "R=10.0pt", "OLD=77.0pt,A=10.0pt",
                                         "B=14.0pt", "P=9.0pt"])
    }

    func testBeginDocumentSelectsTheActiveClassNormalFont() throws {
        let files = ["main.tex": #"\documentclass{custom}\begin{document}A\end{document}"#,
                     "custom.cls": #"\def\normalsize{\fontsize{16}{21}\selectfont}\AtBeginDocument{\typeout{BASE=\the\baselineskip}}"#]
        let doc = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertEqual(doc.messages, ["BASE=21.0pt"])
        XCTAssertEqual(doc.pages.first?.runs.first?.sizeSP, 16*65536)
    }

    func testRequestDefersApplicationAndGroupRestoresOuterRequest() throws {
        let result = try evaluate(#"""
        \makeatletter\fontsize{14}{19}
        {\fontsize{9}{10}\selectfont\typeout{INNER=\f@size/\the\baselineskip}X}
        \typeout{RESTORED=\f@size/\the\baselineskip}
        \selectfont\typeout{OUTER=\f@size/\the\baselineskip}Y\selectfont\bye
        """#)
        // Baseline assignments now run in the format's size@update after the
        // physical selection. Assert the visible state, not event compression.
        XCTAssertEqual(result.messages, ["INNER=9/10.0pt", "RESTORED=14/13.0pt", "OUTER=14/19.0pt"])
    }

    func testReferenceInternalDimensionAndFrozenRequestedValues() throws {
        let result = try evaluate(#"""
        \makeatletter\newdimen\testsize\testsize=12pt\fontsize{\testsize}{13}\testsize=9pt
        \selectfont\typeout{A=\f@size/\the\baselineskip}
        \def\baselinestretch{1.5}\selectfont\typeout{B=\the\baselineskip}
        \setlength{\fontsize}{11pt}\fontsize=10pt\typeout{LEGACY=\the\fontsize}
        """#)
        XCTAssertEqual(result.messages, ["A=12/13.0pt","B=19.5pt","LEGACY=10.0pt"])
    }

    func testUnsupportedShapeOfDimensionReportsSource() throws {
        for arguments in ["{bad}{12pt}", "{10pt}{12pt plus 2pt}", "{16384pt}{12pt}", "{2048pt}{12pt}", "{-3}{12}"] {
            XCTAssertThrowsError(try evaluate("\\fontsize" + arguments + "\\selectfont")) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.point.file, "main.tex")
            }
        }
    }

    func testLargeRequestedBaselineCanScaleToOrdinaryLayout() throws {
        let source = #"""
        \makeatletter\linespread{0.003}\fontsize{10}{5000pt}\selectfont
        \typeout{BAREN-SCALED|\the\baselineskip|\number\ht\strutbox|\number\dp\strutbox}
        X\bye
        """#
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                       fontProfile: .computerModern)
        XCTAssertEqual(result.messages, ["BAREN-SCALED|15.0299pt|689496|295503"])
        XCTAssertEqual(result.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text), ["X"])
    }
}
