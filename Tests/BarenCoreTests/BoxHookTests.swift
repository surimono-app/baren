import XCTest
@testable import BarenCore

final class BoxHookTests: XCTestCase {
    func testSavedAliasesCopiesAndScopedBoxHooks() throws {
        let source = #"""
        \documentclass{baren}\begin{document}
        \let\oldhook\everyhbox\oldhook{\message{H}}
        \everyvbox{\message{V}\kern3pt}\everycr{NotInABox}
        \setbox0=\vbox{\hbox{A}}{\everyhbox{}\setbox1=\hbox{B}}
        \setbox1=\hbox{C}\toks0=\everycr
        \message{CR=\the\toks0}\end{document}
        """#
        let doc = try Baren.compile(entry: "paper.tex", files: ["paper.tex": source])
        XCTAssertEqual(doc.messages, ["V", "H", "H", "CR=NotInABox"])
    }

    func testDimensionCoefficientAndLaTeXEmptyAlias() throws {
        let source = #"""
        \documentclass{baren}\makeatletter\newdimen\probe\probe=2.5pt
        \edef\coefficient{\strip@pt\probe}
        \ifx\empty\@empty\message{coefficient=\coefficient}\fi
        \probe=\coefficient\probe\message{scaled=\number\probe}
        \begin{document}X\end{document}
        """#
        let doc = try Baren.compile(entry: "paper.tex", files: ["paper.tex": source])
        XCTAssertEqual(doc.messages, ["coefficient=2.5", "scaled=409600"])
    }

    func testUTF8InputSelectionIsProfileSpecific() throws {
        let source = #"\documentclass{baren}\def\enc{utf8}\epTeXinputencoding \enc\relax\begin{document}X\end{document}"#
        XCTAssertNoThrow(try Baren.compile(entry: "paper.tex", files: ["paper.tex": source], engineProfile: .upTeX))
        XCTAssertThrowsError(try Baren.compile(entry: "paper.tex", files: ["paper.tex": source]))
        XCTAssertThrowsError(try Baren.compile(entry: "paper.tex", files: ["paper.tex": source.replacingOccurrences(of: "utf8", with: "sjis")], engineProfile: .upTeX)) {
            XCTAssertTrue(String(describing: $0).contains("input encoding"))
        }
    }
}
