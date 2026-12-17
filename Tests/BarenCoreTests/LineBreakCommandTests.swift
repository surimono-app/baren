import XCTest
@testable import BarenCore

final class LineBreakCommandTests: XCTestCase {
    private func compile(_ body: String, preamble: String = "") throws -> PageDocument {
        let source = #"\documentclass{baren}\pagestyle{empty}"# + preamble +
            #"\begin{document}"# + body + #"\par\end{document}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    private let probeClass = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#

    func testJapaneseNewlineRetainsAnExplicitLeadingSkip() throws {
        // platex and uplatex put a null box at the beginning of the new
        // line. latex and pdflatex discard glue before the next character.
        for (command, extra) in [(#"\\"#, 0), (#"\newline "#, 0), (#"\\*"#, 0),
                                 (#"\\[3pt]"#, 196_608), (#"\\*[1.5pt]"#, 98_304)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \noindent Ag\#(command)\hskip4pt Xy\par
            \noindent Ag\#(command)\par
            \edef\last{\number\prevgraf/\number\badness}\typeout{PFX:line=\last}
            \noindent By\par\end{document}
            """#
            for profile in [BarenEngineProfile.dvi, .standard, .pdfTeX, .pTeX, .upTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": probeClass],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let a = try XCTUnwrap(runs.first { $0.text.hasPrefix("A") })
                let x = try XCTUnwrap(runs.first { $0.text.hasPrefix("X") })
                let label = "\(profile) \(command)"
                XCTAssertEqual(x.xSP - a.xSP, profile.isJapanese ? 4 * 65_536 : 0, label)
                XCTAssertEqual(x.ySP - a.ySP, 12 * 65_536 + Int64(extra), label)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               [profile.isJapanese ? "PFX:line=2/0" : "PFX:line=2/10000"], label)
            }
        }
    }

    func testJapaneseNewlineWithMixedTextAndWithAnOpeningBracket() throws {
        // Measured in the DVI output of platex and uplatex. The opening
        // quotation mark has different JFM spacing in min10 and upjisr-h.
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            for (tail, shift, vertical) in [
                (#"\\[3pt]   本B"#, 0, 15),
                (#"\\[3pt]\hskip4pt 本B"#, 262_144, 15),
                (#"\\[2pt]\\「本」"#, profile == .pTeX ? 300_288 : 315_300, 26)
            ] {
                let source = #"""
                \documentclass{probe}\pagestyle{empty}\parindent=0pt
                \begin{document}\noindent 日A\#(tail)\par\noindent By\par\end{document}
                """#
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": probeClass],
                                            fontProfile: .computerModern, engineProfile: profile)
                let runs = doc.pages.flatMap(\.runs)
                let first = try XCTUnwrap(runs.first { $0.text == "日" })
                let target = try XCTUnwrap(runs.first { $0.text == (tail.contains("「") ? "「" : "本") })
                XCTAssertEqual(target.xSP - first.xSP, Int64(shift), "\(profile) \(tail)")
                XCTAssertEqual(target.ySP - first.ySP, Int64(vertical * 65_536), "\(profile) \(tail)")
            }
        }
    }

    func testJapaneseNewlineUsesLiveHelpersAndPreservesSavedMeanings() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \begin{document}\makeatletter
        \let\Saved\\
        \def\null{\hbox{N}\typeout{PFX:null}}
        \def\ignorespaces{\typeout{PFX:ignore}}
        \noindent A\Saved*[2pt]B\par
        {\def\@gnewline#1{\penalty-10000 \typeout{PFX:override}}\noindent C\\D\par}
        \noindent E\newline F\par\end{document}
        """#
        for profile in [BarenEngineProfile.pTeX, .dvi, .upTeX, .standard, .pdfTeX] {
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": probeClass],
                                        fontProfile: .computerModern, engineProfile: profile)
            let suffix = profile.isJapanese ? ["PFX:null", "PFX:ignore"] : []
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, suffix + ["PFX:override"] + suffix)
            XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.text).joined(), profile.isJapanese ? "ANBCDENF" : "ABCDEF")
        }
    }

    func testLevelsInspectAndRestoreJustOnePositiveSkip() throws {
        let preamble = #"""
        \makeatletter
        \@lowpenalty=13\@medpenalty=29\@highpenalty=42
        \def\snap{\edef\values{P=\the\lastpenalty;\the\lastskip;\the\lastkern}\typeout{\values}}
        \makeatother
        """#
        for (name, sign) in [(#"\linebreak"#, -1), (#"\nolinebreak"#, 1)] {
            for (level, magnitude) in [("[0]", 0), ("[1]", 13), ("[2]", 29), ("[3]", 42),
                                       ("[4]", 10000), ("", 10000), ("[5]", 10000), ("[-1]", 10000)] {
                let op = name + level
                let body = #"""
                \noindent A\#(op)\snap B\par
                \noindent A\hskip 2pt plus3pt minus1pt \#(op)\snap\unskip\snap B\par
                \noindent A\hskip -2pt \#(op)\snap B\par
                \noindent A\hfil \#(op)\snap B\par
                \noindent A\kern2pt\hskip1pt \#(op)\snap\unskip\snap\unpenalty\snap B\par
                """#
                let doc = try compile(body, preamble: preamble)
                let pen = "P=\(sign * magnitude);0.0pt;0.0pt"
                XCTAssertEqual(doc.messages, [pen, "P=0;2.0pt plus 3.0pt minus 1.0pt;0.0pt", pen, pen, pen,
                                               "P=0;1.0pt;0.0pt", pen, "P=0;0.0pt;2.0pt"], op)
            }
        }
    }

    func testDefaultAndExplicitLineBreaksMatchReferenceParagraph() throws {
        for (command, suffix) in [(#"\linebreak"#, ""), (#"\nolinebreak"#, "An-")] {
            for level in ["", "[4]"] {
                let doc = try compile(#"\hsize=116pt\noindent Text proof with some words. "# +
                                      command + level + " Another sentence here. A third sentence also fits.")
                let runs = try XCTUnwrap(doc.pages.first).runs
                let first = try XCTUnwrap(runs.first)
                XCTAssertEqual(runs.filter { $0.ySP == first.ySP }.map(\.text).joined(),
                               "Textproofwithsomewords." + suffix, command + level)
            }
        }
    }

    func testVerticalModeAndMalformedLevelsStop() {
        for op in [#"\linebreak"#, #"\nolinebreak"#] {
            XCTAssertThrowsError(try compile(op + "[1]No paragraph.")) {
                XCTAssertTrue(String(describing: $0).contains("no line here to end"), "\($0)")
            }
            XCTAssertThrowsError(try compile(#"\noindent A"# + op + "[X]B")) {
                XCTAssertTrue(String(describing: $0).contains("Expected integer"), "\($0)")
            }
        }
    }
}
