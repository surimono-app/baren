import XCTest
@testable import BarenCore

final class GlueAssignmentOrderTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}
        \def\sample#1{\relax\edef\r{\number\gluestretchorder#1/\number\glueshrinkorder#1}\typeout{ORDER:\r}}
        \begin{document}\parskip0pt\relax \#(body)\noindent Z\par\end{document}
        """#
        let files = ["main.tex": source, "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize\onecolumn"#]
        return try Baren.compile(entry: "main.tex", files: files, fontProfile: .computerModern)
    }

    private func orders(_ doc: PageDocument) -> [String] {
        doc.messages.filter { $0.hasPrefix("ORDER:") }.map { String($0.dropFirst(6)) }
    }

    func testZeroSpaceSkipRestoresTheFontSpaceAndResetsBothOrders() throws {
        for value in ["0pt plus0fil", "0pt minus0fill", "0pt plus0fill minus0fil"] {
            let doc = try compile(#"\spaceskip="# + value + #"\sample{\spaceskip}\noindent A B\par"#)
            XCTAssertEqual(orders(doc), ["0/0"], value)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let a = try XCTUnwrap(runs.first { $0.text == "A" })
            let b = try XCTUnwrap(runs.first { $0.text == "B" })
            XCTAssertEqual(b.xSP - a.xSP, 709_974, value)
        }
    }

    func testGlobalAssignmentArithmeticAndMathGlueUseTheSameRule() throws {
        let doc = try compile(#"""
        \skip24=1pt plus0fill minus0fil\sample{\skip24}
        \begingroup\skip24=0pt plus0fill minus0fil\sample{\skip24}\endgroup\sample{\skip24}
        \begingroup\global\skip24=0pt plus0fill minus0fil\endgroup\sample{\skip24}
        \skip24=1sp plus0fill minus0fil\divide\skip24 by3\sample{\skip24}
        \skip24=0pt plus1fil\multiply\skip24 by0\sample{\skip24}
        \skip24=0pt plus1fil\advance\skip24 by0pt plus-1fil\sample{\skip24}
        \muskip24=0mu plus0fill minus0fil\sample{\mutoglue\muskip24}
        \thinmuskip=0mu plus0fill minus0fil\sample{\mutoglue\thinmuskip}
        """#)
        XCTAssertEqual(orders(doc), ["2/1", "0/0", "2/1"] + Array(repeating: "0/0", count: 6))
    }

    func testSentenceSpaceLengthCommandsAndUnassignedExpressions() throws {
        let doc = try compile(#"""
        \xspaceskip=0pt plus0fill minus0fil\sample{\xspaceskip}
        \sfcode65=3000\relax\noindent A B\par
        \setlength{\skip24}{0pt plus0fill minus0fil}\sample{\skip24}
        \setlength{\spaceskip}{0pt plus0fil}\sample{\spaceskip}
        \setlength{\skip24}{0pt plus1fil}\addtolength{\skip24}{0pt plus-1fil}\sample{\skip24}
        \edef\r{\number\gluestretchorder\glueexpr0pt plus0fill\relax}\typeout{ORDER:\r}
        """#)
        XCTAssertEqual(orders(doc), ["0/0", "0/0", "0/0", "0/0", "2"])
        let runs = try XCTUnwrap(doc.pages.first).runs
        let a = try XCTUnwrap(runs.first { $0.text == "A" })
        let b = try XCTUnwrap(runs.first { $0.text == "B" })
        XCTAssertEqual(b.xSP - a.xSP, 782_792)
    }

    func testPreambleHonorsGlobalDefsWhileTheCellUsesOrdinaryAssignment() throws {
        let doc = try compile(#"""
        \setbox7=\vbox{\globaldefs=1\relax\halign{\tabskip=0pt plus0fill minus0fil #\cr
            \globaldefs=0\relax\sample{\tabskip}A\cr}}
        \sample{\tabskip}
        \setbox7=\vbox{\halign{#\cr\tabskip=0pt plus0fill minus0fil\sample{\tabskip}A\cr}}
        \sample{\tabskip}
        """#)
        XCTAssertEqual(orders(doc), ["2/1", "2/1", "0/0", "2/1"])
    }

    func testRawSkipsAndTheAlignmentPreamblePreserveTheScannedOrders() throws {
        let doc = try compile(#"""
        \tabskip=0pt plus0fill minus0fil\sample{\tabskip}
        \setbox7=\vbox{\halign{\tabskip=0pt plus0fill minus0fil #\cr\sample{\tabskip}A\cr}}
        \sample{\tabskip}
        \noindent A\hskip0pt plus0fill minus0fil\sample{\lastskip}B\par
        \skip24=0pt plus1sp minus0fil\sample{\skip24}
        \skip24=0pt plus0fill minus1sp\sample{\skip24}
        """#)
        XCTAssertEqual(orders(doc), ["0/0", "2/1", "0/0", "2/1", "0/1", "2/0"])
    }
}
