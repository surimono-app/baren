import XCTest
@testable import BarenCore

final class ParagraphShrinkTests: XCTestCase {
    private func typeset(_ body: String, engine: BarenEngineProfile = .dvi) throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \begin{document}
        \#(body)
        \noindent Z\par\end{document}
        """#
        _ = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                              fontProfile: .computerModern, engineProfile: engine)
    }

    private func assertInvalid(_ body: String, engine: BarenEngineProfile = .dvi,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try typeset(body, engine: engine), body, file: file, line: line) {
            XCTAssertTrue(String(describing: $0).contains("Infinite glue shrinkage found in a paragraph"),
                          "\(body) — \($0)", file: file, line: line)
        }
    }

    func testRejectsEachRetainedNodeBeforeCombiningShrinkOrders() {
        for engine in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            assertInvalid(#"\noindent A\hss B\par"#, engine: engine)
            assertInvalid(#"\noindent\hskip1pt minus-2filll\relax B\par"#, engine: engine)
        }
        for body in [
            #"\noindent A\hss\hskip0pt minus-1fil\relax B\par"#,
            #"\noindent A\hss\hfil\par"#, #"\noindent A\hss\kern0pt\par"#,
            #"\noindent A\hss\penalty-10000 B\par"#, #"\noindent A\penalty-10000\hss B\par"#,
            #"\noindent A\hss\special{}\par"#, #"\noindent A\hss\mark{}\par"#,
            #"\noindent A\hss\hss\kern0pt\unkern\par"#, #"\noindent $x$\hss B\par"#,
            #"\spaceskip=2pt minus1fil\relax\noindent A B\par"#,
            #"\noindent A$B\hss C$D\par"#, #"\noindent A$$B$$D\hss E\par"#,
            #"\noindent A\vbox{\noindent B\hss C\par}D\par"#,
            #"\setbox4=\hbox{B\hss}\noindent A\unhcopy4 C\par"#
        ] {
            assertInvalid(body)
        }
    }

    func testChecksParagraphParametersAtTheEndOfTheParagraph() throws {
        for name in ["leftskip", "rightskip", "parfillskip"] {
            assertInvalid(#"{\noindent AB\\#(name)=1pt minus1fill\relax\par}"#)
        }
        try typeset(#"{\leftskip=1pt minus1fil\relax\noindent A} B\par"#)
        try typeset(#"\parfillskip=1pt minus1fil\relax\noindent AB\parfillskip=0pt plus1fil\par"#)
        try typeset(#"\leftskip=1pt minus1fil\relax\hbox{AB}\leftskip=0pt\relax"#)
    }

    func testFinalKernPreservesGlueInTheShippedLineUntilRemoved() throws {
        // Both \hfil and \parfillskip stretch. Keeping 12pt at the end
        // changes the X-to-A distance from 60pt to 54pt.
        for (tail, distance) in [(#"\hskip5pt\kern7pt"#, Int64(3_538_944)),
                                 (#"\hskip5pt\kern7pt\unkern"#, 3_932_160),
                                 (#"\hskip5pt\kern7pt\unskip"#, 3_538_944),
                                 (#"\hfil\kern0pt"#, 2_785_280),
                                 (#"\hskip1pt\kern-7pt"#, 4_128_768)] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \hsize=120pt\relax\noindent X\hfil A\#(tail)\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
            let runs = doc.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first { $0.text == "X" })
            let second = try XCTUnwrap(runs.first { $0.text == "A" })
            XCTAssertEqual(second.ySP, first.ySP, tail)
            XCTAssertEqual(second.xSP - first.xSP, distance, tail)
        }
    }

    func testAutomaticJapaneseGlueIsCheckedAfterSpacingHasBeenResolved() throws {
        for (profile, font) in [(BarenEngineProfile.pTeX, "min10"), (.upTeX, "upjisr-h")] {
            let start = #"\jfont\ja=\#(font) at 10pt\ja\autospacing\autoxspacing\noindent "#
            assertInvalid(start + #"\kanjiskip=0pt minus1fil\relax 日本語\par"#, engine: profile)
            assertInvalid(start + #"\xkanjiskip=0pt minus-1fill\relax A日B\par"#, engine: profile)
            try typeset(start + #"\kanjiskip=0pt minus1fil\relax \hbox{日本語}\par"#, engine: profile)
            try typeset(start + #"\xkanjiskip=0pt minus0fil\relax A日B\par"#, engine: profile)
        }
    }

    func testIgnoresRemovedNodesAndAlreadyPackedMaterial() throws {
        for body in [
            #"\noindent A\hss\par"#, #"\noindent\hss\par"#, #"\indent\hss\par"#,
            #"\noindent A\hss\unskip B\par"#, #"\noindent A\hskip1pt minus0fil\relax B\par"#,
            #"\noindent A\hss\kern0pt\unkern\par"#, #"\noindent A\llap{X}\rlap{Y}B\par"#,
            #"\noindent A\hbox to20pt{\hss B\hss}C\par"#, #"\noindent A\makebox[20pt]{B}C\par"#,
            #"\noindent A\vbox{\halign{\hss#\hss\cr X\cr Y\cr}}C\par"#,
            #"\noindent A$\left(C\hss D\right)$E\par"#, #"\noindent A$B\mathrel{\hss}D$E\par"#,
            #"\noindent A\hbox{B\hss C}D\par"#, #"\noindent A\hbox{$B\hss C$}D\par"#,
            #"\noindent A$B_{C\hss D}$E\par"#, #"\noindent A$$B\hss C$$D\par"#,
            #"\setbox4=\hbox{B\hss}\noindent A\unhbox4\unskip C\par"#
        ] {
            XCTAssertNoThrow(try typeset(body), body)
        }
    }
}
