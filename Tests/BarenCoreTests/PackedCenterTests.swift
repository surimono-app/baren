import Foundation
import XCTest
@testable import BarenCore

final class PackedCenterTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/box-center")
    }

    private func evaluate(_ source: String) throws -> CompilationOutput {
        // Match article's initial list and paragraph values. The separate
        // comparison tool uses the unchanged original article.cls and DVI.
        let source = source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                 with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10}{12}\selectfont}\normalsize
        \topsep=8pt plus2pt minus4pt\partopsep=2pt plus1pt minus1pt
        \parskip=0pt plus1pt\parindent=15pt\hsize=345pt\linewidth=345pt
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern)
    }

    func testCenterUsesLivePenaltiesOnBothSidesOfTheList() throws {
        for (start, end, expected) in [(-10000, 0, ["A", "BC"]), (0, -10000, ["AB", "C"]),
                                       (-10000, -10000, ["A", "B", "C"]), (0, 0, ["ABC"])] {
            let output = try evaluate(#"""
            \documentclass{article}\pagestyle{empty}
            \makeatletter\@beginparpenalty=\#(start)\relax\@endparpenalty=0\makeatother
            \begin{document}
            \noindent A\par
            \begin{center}B\makeatletter\@endparpenalty=\#(end)\relax\makeatother\end{center}
            \noindent C
            \end{document}
            """#)
            XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, expected)
        }
    }

    func testCenterEntryAtTheTopCannotShipAnEmptyPage() throws {
        let output = try evaluate(#"""
        \documentclass{article}\pagestyle{empty}
        \makeatletter\@beginparpenalty=-10000\relax\makeatother
        \begin{document}\begin{center}B\end{center}\noindent C\end{document}
        """#)
        XCTAssertEqual(output.document.pages.map { $0.runs.map(\.text).joined() }, ["BC"])
    }

    func testStoredDimensionsMatchFrozenOriginalLaTeX() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        for name in cases.keys.sorted() where !name.contains("/") {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            let actual = try evaluate(source)
            XCTAssertEqual(actual.document.messages.filter { $0.hasPrefix("BAREN-") },
                           cases[name]?["trace"] as? [String], name)
        }
    }

    func testCopyReusesCenteredMaterialAndTakingBoxVoidsRegister() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("reuse.tex"), encoding: .utf8)
        let document = try evaluate(source).document
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "Reusable.Reusable.Reusable.")
        XCTAssertEqual(document.messages.last, "BAREN-CONSUMED=0/0/0")
    }

    func testPackedCenterDoesNotChangeFollowingParagraphIndent() throws {
        let source = #"""
        \documentclass{article}\pagestyle{empty}\begin{document}
        \hsize=100pt\parindent=15pt
        A\par
        \setbox0=\vbox{\hsize=60pt\begin{center}B\end{center}}
        C\par\end{document}
        """#
        let document = try evaluate(source).document
        let runs = document.pages.flatMap(\.runs)
        XCTAssertEqual(runs.map(\.text).joined(), "AC")
        XCTAssertEqual(runs.first?.xSP, runs.last?.xSP)
    }

    func testUnsupportedMaterialAndGlobalDefinitionsRemainDiagnostics() throws {
        for (name, diagnostic) in [
            ("negative/unsupported-special.tex", "Unsupported material in a packed vbox: \\special"),
            ("negative/globaldefs.tex", "Nonzero globaldefs is unsupported")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), "\(name): \(error)")
            }
        }
    }
}
