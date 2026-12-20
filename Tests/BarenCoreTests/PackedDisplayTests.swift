import XCTest
@testable import BarenCore

final class PackedDisplayTests: XCTestCase {
    private func compile(_ body: String) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \baselineskip=12pt\parindent=15pt\parskip=0pt
        \abovedisplayskip=10pt\belowdisplayskip=10pt
        \abovedisplayshortskip=0pt\belowdisplayshortskip=6pt
        \setbox0=\vbox{\hsize=155pt\linewidth=\hsize
        \#(body)}
        \typeout{BOX=\the\wd0/\the\ht0/\the\dp0}
        \box0\noindent End.\par
        \end{document}
        """#], fontProfile: .computerModern, engineProfile: .dvi)
    }

    func testKernelBracketsHaveBothMeaningsAcrossEngineProfiles() throws {
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX, .pTeX, .upTeX] {
            let job = EngineJob(project: .memory(["main.tex": .text(#"\bye"#)]), engineProfile: profile)
            _ = try job.run("main.tex")
            for name in ["[", "[ "] {
                XCTAssertTrue(try job.hasKernelMeaning(job.controlToken(name), named: name), profile.rawValue)
            }
        }
    }

    func testOnlyTheKernelBracketAddsTheVerticalModePrefix() throws {
        let kernel = try compile(#"\[y^2=3\]"#)
        XCTAssertEqual(kernel.messages, ["BOX=155.0pt/33.94444pt/0.0pt"])
        for definition in [#"\def\[{$$}\def\]{$$}"#,
                           #"\DeclareRobustCommand{\[}{$$}\DeclareRobustCommand{\]}{$$}"#] {
            let changed = try compile(definition + #"\[y^2=3\]"#)
            XCTAssertEqual(changed.messages, ["BOX=155.0pt/19.94444pt/0.0pt"], definition)
            XCTAssertEqual(changed.pages.flatMap(\.runs).map(\.text), kernel.pages.flatMap(\.runs).map(\.text))
        }
    }

    func testPlainMacroCanAlsoStartDisplayMath() throws {
        let doc = try Baren.compile(entry: "main.tex", files: [
            "main.tex": #"\def\[{$}\def\]{$}\[x\]\bye"#
        ], fontProfile: .computerModern)
        XCTAssertTrue(doc.pages.flatMap(\.runs).contains { $0.text == "x" })
    }

    func testKernelBracketAtNewParagraphClearsThePreviousBoxDepth() throws {
        let doc = try compile(#"\noindent A.\par\[y^2=3\]"#)
        XCTAssertEqual(doc.messages, ["BOX=155.0pt/40.77776pt/0.0pt"])
    }

    func testConsecutiveNumberedDisplaysSurvivePacking() throws {
        let doc = try compile(#"""
        \vrule height10pt width0pt depth0pt\begin{equation}x=1\end{equation}\begin{equation}y=2\end{equation}
        """#)
        XCTAssertEqual(doc.messages, ["BOX=155.0pt/48.5pt/0.0pt"])
        let runs = try XCTUnwrap(doc.pages.first).runs
        XCTAssertEqual(runs.map(\.text).joined(), "x=1(1)y=2(2)End.")
        let x = try XCTUnwrap(runs.first { $0.text == "x" })
        let y = try XCTUnwrap(runs.first { $0.text == "y" })
        XCTAssertEqual(y.ySP - x.ySP, 18 * 65_536)
    }

    func testDisplayTagAndWriteStayInStoredMaterialUntilUse() throws {
        let doc = try compile(#"""
        $$x=4\write16{SHIP=\thepage}\eqno(5)$$
        """#)
        XCTAssertEqual(doc.messages, ["BOX=155.0pt/20.5pt/0.0pt", "SHIP=1"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), "x=4(5)End.")
    }

    func testDisplayedEquationAdvancesPrevgrafByThreeEvenWithSeparateTag() throws {
        for tag in [#"\eqno(1)"#, #"\leqno(2)"#] {
            for (tail, count) in [("", 4), ("b", 5)] {
                let doc = try compile(#"""
                \hsize=28pt\noindent a$$x\#(tag)$$\#(tail)\par
                \edef\actual{\number\prevgraf}\typeout{PG=\actual}
                """#)
                XCTAssertEqual(doc.messages.first, "PG=\(count)", tag + tail)
            }
        }
    }

    func testDisplaySkipAndNewParagraphAfterFormula() throws {
        let doc = try compile(#"\vrule height10pt width0pt depth0pt\begin{equation}a=7\end{equation} After."#)
        XCTAssertEqual(doc.messages, ["BOX=155.0pt/40.0pt/0.0pt"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined().filter { !$0.isWhitespace }, "a=7(1)After.End.")
    }
}
