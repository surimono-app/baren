import XCTest
@testable import BarenCore

final class InlineMathBreakTests: XCTestCase {
    private func typeset(_ body: String, width: Int = 30, options: String = "") throws -> BarenPage {
        let source = #"\documentclass{baren}\begin{document}\parindent=0pt\rightskip=0pt plus 1fil\hsize="#
            + String(width) + "pt " + options + #"\noindent "# + body + #"\par\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        return try XCTUnwrap(document.pages.first)
    }

    private func lines(_ page: BarenPage) -> [String] {
        let baselines = Dictionary(grouping: page.runs, by: \.ySP)
        return baselines.keys.sorted().map { baselines[$0]!.map(\.text).joined() }
    }

    func testThirtyPointFrontierMatchesReferencePositionsForEveryGlyph() throws {
        // Real upLaTeX article, TFM size 10pt, relative to the first glyph.
        let page = try typeset("$A+B+C+D=E+F+G$")
        XCTAssertEqual(lines(page), ["A+", "B+", "C+", "D=", "E+", "F+G"])
        let origin = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(page.runs.map { $0.xSP - origin.xSP },
                       [0,637153,0,675609,0,660908,0,742828,0,667188,0,658088,1313446])
    }

    func testParametersAreScopedAndReadAtConversion() throws {
        let local = try typeset(#"{\relpenalty=-10000 $A=B+C$}$D=E$"#, width: 200, options: #"\relpenalty=10000 "#)
        XCTAssertEqual(lines(local), ["A=", "B+CD=E"])
        let late = try typeset(#"$A+B=C+D\binoppenalty=-10000\relpenalty=10000$"#, width: 200)
        XCTAssertEqual(lines(late), ["A+", "B=C+", "D"])
        let alias = try typeset(#"\let\rb\relpenalty\rb=10000\advance\rb by -20000 $A=B$"#, width: 200)
        XCTAssertEqual(lines(alias), ["A=", "B"])
    }

    func testSuppressionUsesImmediateNodeAndAtomClass() throws {
        let plain = try typeset("$A==B=C$", width: 18)
        let interveningStyle = try typeset(#"$A=\textstyle=B=C$"#, width: 18)
        XCTAssertEqual(lines(plain), ["A==", "B=", "C"])
        XCTAssertEqual(lines(interveningStyle), ["A=", "=", "B=", "C"])
        let grouped = try typeset(#"$A+{B+C}+D=E$"#, width: 150, options: #"\binoppenalty=-10000 "#)
        XCTAssertEqual(lines(grouped), ["A+", "B+C+", "D=E"])
    }

    func testSpecialStartsTheNewLineAndProtectsFollowingMathSpace() throws {
        // pdfTeX, cmr10. The automatic penalty precedes the special. The
        // following thick/medium mu glue then survives line-start trimming.
        for (op, space) in [("=", Int64(182_040)), ("+", Int64(145_632))] {
            let page = try typeset("$A" + op + #"\special{}B$"#, width: 100,
                                   options: #"\relpenalty=-10000\binoppenalty=-10000 "#)
            XCTAssertEqual(lines(page), ["A" + op, "B"])
            let marker = try XCTUnwrap(page.rules.first { $0.dviEmptySpecial != nil })
            XCTAssertEqual(marker.xSP, page.runs.first?.xSP)
            XCTAssertEqual(marker.ySP, page.runs.last?.ySP)
            XCTAssertEqual(marker.xSP + space, page.runs.last?.xSP)
        }
    }

    func testSpecialInterruptsAnOtherwiseAdjacentLigature() throws {
        let joined = try typeset(#"$\mathrm{fi}$"#)
        let split = try typeset(#"$\mathrm{f\special{}i}$"#)
        XCTAssertEqual(joined.runs.compactMap(\.texSlot), [12])
        XCTAssertEqual(split.runs.compactMap(\.texSlot), [102, 105])
        let marker = try XCTUnwrap(split.rules.first { $0.dviEmptySpecial != nil })
        XCTAssertEqual(marker.xSP, split.runs.last?.xSP)
    }

    func testExplicitPenaltyDiscardsFollowingSpacesAndSurround() throws {
        let explicit = try typeset(#"$A=\penalty-10000\kern2pt\mskip3mu B+C$"#, width: 100)
        XCTAssertEqual(lines(explicit), ["A=", "B+C"])
        XCTAssertEqual(explicit.runs.first?.xSP, explicit.runs[2].xSP)
        let terminal = try typeset(#"$A=\penalty-10000$ xx"#, width: 100, options: #"\mathsurround=5pt "#)
        XCTAssertEqual(lines(terminal), ["A=", "xx"])
        XCTAssertEqual(terminal.runs[0].xSP - terminal.runs[2].xSP, 5 * 65536)
    }

    func testRestrictedBoxesAndNestedScriptsIgnoreInternalPenalties() throws {
        let box = try typeset(#"\hbox{$A\penalty-10000 B+C$} $D+E$"#)
        XCTAssertEqual(lines(box), ["AB+C", "D+E"])
        let script = try typeset(#"$A^{B\penalty-10000 C}+D$"#, width: 150)
        let first = try XCTUnwrap(script.runs.first)
        XCTAssertEqual(first.ySP, script.runs.last?.ySP)
        XCTAssertEqual(script.runs[1].ySP, script.runs[2].ySP)
        XCTAssertLessThan(script.runs[1].ySP, first.ySP)
    }

    func testPackedClosingSurroundRemainsInsideItsBox() throws {
        let page = try typeset(#"AA \hbox{$A$} B C"#, width: 31, options: #"\mathsurround=5pt "#)
        XCTAssertEqual(lines(page), ["AA", "AB", "C"])
        XCTAssertEqual(page.runs[2].xSP - page.runs[0].xSP, 5 * 65536)
    }

    func testEarlierBreakDiscardsFollowingPenaltyAndGlueChain() throws {
        let page = try typeset(#"$A\penalty-10000\kern4pt\penalty0\mskip8mu B+C$"#, width: 40)
        XCTAssertEqual(lines(page), ["A", "B+C"])
        XCTAssertEqual(page.runs[0].xSP, page.runs[1].xSP)
        let terminal = try typeset(#"$A\penalty-10000\kern4pt\penalty0\mskip8mu$ ZZ"#,
                                   width: 40, options: #"\mathsurround=2pt "#)
        XCTAssertEqual(lines(terminal), ["A", "ZZ"])
        XCTAssertEqual(terminal.runs[0].xSP - terminal.runs[1].xSP, 2 * 65536)
    }

    func testJapaneseWidowPenaltyPrecedesIndependentMathOffBreak() throws {
        let source = #"""
        \documentclass{baren}\jfont\ja=upjisr-h at 10pt
        \begin{document}\parindent=0pt\hsize=40pt\kanjiskip=0pt plus 1pt minus 1pt
        \autospacing\autoxspacing\ja\rightskip=0pt plus 1fil\mathsurround=2pt
        \jcharwidowpenalty=500\noindent 日本$A+B=C+D$語の組版$E=F+G$本\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                    fontProfile: .computerModern, engineProfile: .upTeX)
        XCTAssertEqual(lines(try XCTUnwrap(doc.pages.first)), ["日本", "A+B=", "C+D", "語の組版", "E=", "F+G", "本"])
    }

    func testJapaneseWidowDetectionSeesSingleMathCharactersAndZeroWidthStruts() throws {
        // The pTeX min10 and upTeX upjisr-h advances differ. Both engines
        // clear the candidate at a rule, including an invisible final strut.
        for (engine, font) in [(BarenEngineProfile.pTeX, "min10"), (.upTeX, "upjisr-h")] {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}
            \begin{document}
            \jfont\probe=\#(font) at 10pt\probe
            \parindent=0pt\hsize=90pt
            \kanjiskip=0pt plus 1pt minus 1pt \xkanjiskip=2pt plus 1pt minus 1pt
            \jcharwidowpenalty=500\pretolerance=-1\tolerance=5000
            \noindent 一二三四五六七八九十\par
            \noindent 一二三四五六七八九十\penalty10000\vrule height0pt depth2pt width0pt\par
            \noindent 一二三四五六七八九$h$十\par
            \noindent 一二三四五六七八九$h$十\penalty10000\vrule height0pt depth2pt width0pt\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                         fontProfile: .computerModern, engineProfile: engine)
            let first = engine == .pTeX ? ["一二三四五六七八九十"] : ["一二三四五六七八", "九十"]
            XCTAssertEqual(lines(try XCTUnwrap(doc.pages.first)), first + [
                "一二三四五六七八九", "十", "一二三四五六七八九h", "十", "一二三四五六七八九", "h十"
            ], engine.rawValue)
        }
    }

    func testNaturalStandaloneMathIgnoresPenalties() throws {
        let metrics = try EngineJob.fixedFontMetrics.get()
        let ordinary = try DisplayMath.typeset("A+B=C", sizeSP: 655360, metrics: metrics, presentation: .inline)
        let marked = try DisplayMath.typeset(#"A+\penalty-10000 B=C"#, sizeSP: 655360, metrics: metrics, presentation: .inline)
        XCTAssertEqual(ordinary, marked)
    }
}
