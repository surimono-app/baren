import XCTest
@testable import BarenCore

final class FormatDelimiterTests: XCTestCase {
    private func compile(_ source: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex":
            #"\documentclass{baren}\pagestyle{empty}"# + source], fontProfile: .computerModern)
    }

    func testSavedAndRedeclaredSelectorsInOrdinaryAndExtensibleMath() throws {
        let doc = try compile(#"""
        \typeout{D-left=\meaning\lfloor}
        \typeout{D-right=\meaning\rceil}
        \typeout{D-pair=\meaning\|}
        \typeout{D-vertical=\meaning\vert}
        \typeout{D-angle=\meaning\rangle}
        \typeout{D-backslash=\meaning\backslash}
        \let\savedfloor\lfloor
        \DeclareMathDelimiter{\lfloor}{\mathopen}{symbols}{"64}{largesymbols}{"04}
        \DeclareMathDelimiter{\rfloor}{\mathclose}{symbols}{"65}{largesymbols}{"05}
        \typeout{D-changed=\meaning\lfloor}
        \begin{document}
        \noindent $\savedfloor x\rfloor\quad \left\lfloor y\right\rfloor
          \quad\left\lceil z\right\rceil\quad\vert x\Vert
          \quad\left\langle\frac{1}{n}\right\rangle\quad a\backslash b\quad
          \left\lbrace t\right\rbrace \quad\|x\|$
        \end{document}
        """#)
        let meanings = doc.messages.filter { $0.hasPrefix("D-") }.map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        XCTAssertEqual(meanings, [
            #"D-left=\protected macro:->\delimiter "4262304"#,
            #"D-right=\protected macro:->\delimiter "5265307"#,
            #"D-pair=\protected macro:->\delimiter "026B30D"#,
            #"D-vertical=\protected macro:->\delimiter "026A30C"#,
            #"D-angle=\protected macro:->\delimiter "526930B"#,
            #"D-backslash=\protected macro:->\delimiter "026E30F"#,
            #"D-changed=\protected macro:->\delimiter "4264304"#
        ])
        // Two stable passes with pLaTeX and upLaTeX give the same slots.
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [
            98, 120, 101, 100, 121, 101, 100, 122, 101, 106, 120, 107, 10, 49,
            110, 11, 97, 110, 98, 102, 116, 103, 107, 120, 107
        ])
    }

    func testDoubleBarIsIndependentOfTheLiteralAndOfLaterVertChanges() throws {
        let doc = try compile(#"""
        \DeclareMathDelimiter{\Vert}{\mathord}{symbols}{"6A}{largesymbols}{"0C}
        \begin{document}$|\Vert\|\left\|x\right\|$\end{document}
        """#)
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.texSlot), [106, 106, 107, 107, 120, 107])
        XCTAssertThrowsError(try compile(#"""
        \def\lceil{X}\DeclareMathDelimiter{\lceil}{\mathopen}{symbols}{"64}{largesymbols}{"06}
        \begin{document}X\end{document}
        """#))
    }
}
