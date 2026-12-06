import XCTest
@testable import BarenCore

final class MathNegationTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\pagestyle{empty}\begin{document}
        \def\probe#1{\setbox0=\hbox{$#1$}\typeout{\number\wd0/\number\ht0/\number\dp0}\box0\par}
        """# + body + #"\end{document}"#], fontProfile: .computerModern)
    }

    func testNegationUsesOriginalZeroWidthSymbolAndAllMathStyles() throws {
        let document = try compile(#"""
        \probe{a\neq b}\probe{a\ne b}\probe{a\not=b}
        \probe{x_{a\neq b}}\probe{x_{y_{a\neq b}}}
        \probe{a\not\equiv b\not\subset c\not\in D}
        \probe{a{\neq}b}
        """#)
        XCTAssertEqual(document.messages, [
            "1501480/455111/127430", "1501480/455111/127430", "1501480/455111/127430",
            "1324384/282168/187504", "1503963/282168/231559",
            "4020673/455111/127430", "1137400/455111/127430"
        ])
        let negations = document.pages.flatMap(\.runs).filter { $0.texSlot == 54 && $0.texFont?.hasPrefix("cmsy") == true }
        XCTAssertEqual(negations.count, 9)
        XCTAssertTrue(negations.allSatisfy { $0.advanceSP == 0 })
    }

    func testSavedMeaningAndMacroRedefinitionsAreObserved() throws {
        let document = try compile(#"""
        \let\savednot\not\let\savedneq\neq\renewcommand\not{+}
        \probe{a\neq b}
        \let\not\savednot\probe{a\savedneq b}
        \mathcode`=="302B\probe{a\neq b}
        """#)
        XCTAssertEqual(document.messages, ["2011206/455111/54613", "1501480/455111/127430", "1501480/455111/127430"])
    }

    func testTopAndBottomKeepTheirOrdinaryMathClass() throws {
        let document = try compile(#"\probe{A^{\top}B^{\bot}}\probe{\top\bot+\perp}\probe{x_{y^{\top}z_{\bot}}}"#)
        XCTAssertEqual(document.messages, ["1906236/556402/0", "2220944/455111/54613", "1715479/282168/222093"])
    }
}
