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
                let symbol = TeXSymbol.control(name)
                guard case .macro(var macro)? = job.state.definitions[symbol] else {
                    return XCTFail("Missing display opener for \(profile.rawValue)")
                }
                XCTAssertEqual(macro.kernelDisplayOpener, name == "[" ? .command : .implementation)
                // The role belongs to execution, not the token comparison in ifx.
                macro.kernelDisplayOpener = nil
                XCTAssertTrue(job.sameMeaning(.macro(macro), job.state.definitions[symbol],
                                              leftSymbol: symbol, rightSymbol: symbol))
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

    func testSavedKernelOpenerKeepsVerticalSpacingInsideAReplacement() throws {
        let original = try compile(#"A\par\[x\]B"#)
        // The article fixture's two consecutive baselines are 22pt apart.
        let ys = try XCTUnwrap(original.pages.first).runs.prefix(3).map(\.ySP)
        XCTAssertEqual(ys.map { $0 - (ys.first ?? 0) }, [0, 22 * 65_536, 44 * 65_536])
        // Same opening as the token-register fixture. The saved meaning
        // still inserts the kernel's prefix after the wrapper stores #1.
        for opener in [#"\let\savedopen\[\def\[#1{\toks0{#1}\savedopen}A\par\[{saved}x\]B"#,
                       #"\let\savedopen\[\def\[{$$}A\par\savedopen x\]B"#,
                       #"\expandafter\let\expandafter\savedopen\csname[ \endcsname A\par\savedopen x\]B"#] {
            let doc = try compile(opener)
            XCTAssertEqual(doc.messages, original.messages, opener)
            let runs = try XCTUnwrap(doc.pages.first).runs
            XCTAssertEqual(runs.map(\.text), original.pages[0].runs.map(\.text), opener)
            XCTAssertEqual(runs.map(\.ySP), original.pages[0].runs.map(\.ySP), opener)
        }
    }

    func testSavedCommandUsesTheCurrentProtectedBody() throws {
        let plain = try compile(#"A\par$$x$$B"#)
        for command in [#"\["#, #"\savedopen "#] {
            let changed = try compile(#"\let\savedopen\[\expandafter\def\csname[ \endcsname{$$}A\par"#
                                      + command + #"x\]B"#)
            XCTAssertEqual(changed.messages, plain.messages)
            XCTAssertEqual(changed.pages[0].runs.map(\.ySP), plain.pages[0].runs.map(\.ySP))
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

    func testPackedAlignmentRetainsRowGlueAndBothOuterSkips() throws {
        let doc = try compile(#"""
        \hsize=200pt\linewidth=\hsize\jot=3pt
        \vrule height10pt width0pt depth0pt\begin{eqnarray}x&=&1\\y&=&2\end{eqnarray}
        """#)
        XCTAssertEqual(doc.messages, ["BOX=200.0pt/59.5pt/0.0pt"])
        let runs = try XCTUnwrap(doc.pages.first).runs
        let x = try XCTUnwrap(runs.first { $0.text == "x" })
        let y = try XCTUnwrap(runs.first { $0.text == "y" })
        XCTAssertEqual(y.ySP - x.ySP, 15 * 65_536)
        XCTAssertEqual(runs.map(\.text).joined(), "x=1(1)y=2(2)End.")
    }

    func testNoAlignKernsAndPenaltyAppearOnceInTheOuterList() throws {
        let text = #"""
        \documentclass{baren}\begin{document}
        \global\setbox77=\vbox{\hsize=200pt\noindent A.
        $$\halign to\displaywidth{\tabskip=0pt plus1fil$#$\hfil\cr
          a\cr\noalign{\kern2pt\penalty-173\kern3pt}b\cr}$$}
        \copy77\end{document}
        """#
        let job = EngineJob(project: .memory(["main.tex": .text(text)]), fontProfile: .computerModern)
        _ = try job.run("main.tex")
        let nodes = try XCTUnwrap(job.state.boxes[77]?.verticalList)
        let observed = nodes.compactMap { node -> String? in
            switch node {
            case .penalty(-173): return "penalty"
            case .kern(let width): return "kern=\(width)"
            default: return nil
            }
        }
        XCTAssertEqual(observed, ["kern=131072", "penalty", "kern=196608"])
    }

    func testNoAlignRuleResetsDepthAndTheRowOwnsItsDeferredWrite() throws {
        let doc = try compile(#"""
        \hsize=200pt\linewidth=\hsize
        \noindent Text.$$\halign to\displaywidth{\tabskip=0pt plus1fil$\hfil#$&$#$\hfil\cr
        a&=1\write16{AT=\thepage}\cr\noalign{\hrule height1pt}b&=2\cr}$$
        \par\edef\pg{\number\prevgraf}\typeout{PG=\pg}
        """#)
        XCTAssertEqual(doc.messages, ["PG=4", "BOX=200.0pt/46.77776pt/0.0pt", "AT=1"])
        XCTAssertEqual(doc.pages.first?.rules.first?.heightSP, 65_536)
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
