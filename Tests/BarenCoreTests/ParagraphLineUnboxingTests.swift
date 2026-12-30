import Foundation
import XCTest
@testable import BarenCore

final class ParagraphLineUnboxingTests: XCTestCase {
    private struct Reference: Decodable {
        struct Run: Decodable, Equatable {
            let texFont: String?
            let texSlot: Int?
            let sizeSP, xSP, ySP, advanceSP: Int64
        }
        struct Rule: Decodable, Equatable {
            let xSP, ySP, widthSP, heightSP: Int64
        }
        struct Page: Decodable {
            let widthSP, heightSP: Int64
            let runs: [Run]
            let rules: [Rule]
            let paintOrder: [PaintStep]
        }
        struct Document: Decodable { let pages: [Page] }
        struct Case: Decodable {
            let trace: [String]
            let referenceDocument: Document
        }
        let cases: [String: Case]
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/paragraph-line-unboxing")
    }
    private func compile(_ name: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testOriginalTracesAndPhysicalDVIForEveryFiniteCase() throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        // Keep this former boundary's original path, input hash and DVI.
        // LaTeX removes its only glue, so \lastbox returns a void box.
        let names = expected.cases.keys.filter {
            !$0.hasPrefix("negative/") || $0 == "negative/unretained-terminal-glue.tex"
        }.sorted()
        XCTAssertEqual(names.count, 16)
        for name in names {
            let reference = try XCTUnwrap(expected.cases[name])
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("UNBOX:") }, reference.trace, name)
            XCTAssertEqual(document.pages.count, reference.referenceDocument.pages.count, name)
            for (page, original) in zip(document.pages, reference.referenceDocument.pages) {
                XCTAssertEqual(page.widthSP, original.widthSP, name)
                XCTAssertEqual(page.heightSP, original.heightSP, name)
                XCTAssertEqual(page.runs.map {
                    Reference.Run(texFont: $0.texFont, texSlot: $0.texSlot.map(Int.init), sizeSP: $0.sizeSP,
                                  xSP: $0.xSP, ySP: $0.ySP, advanceSP: $0.advanceSP)
                }, original.runs, name)
                XCTAssertEqual(page.rules.map {
                    Reference.Rule(xSP: $0.xSP, ySP: $0.ySP, widthSP: $0.widthSP, heightSP: $0.heightSP)
                }, original.rules, name)
                XCTAssertEqual(page.paintOrder ?? page.runs.indices.map { PaintStep(kind: "run", index: $0) },
                               original.paintOrder, name)
                XCTAssertTrue(page.anchors.isEmpty, name)
            }
        }
    }

    func testExplicitPenaltyPrecedesTheDistinctParagraphEnd() throws {
        // The extra empty line after a forced break has zero depth.
        // The -9999 penalty is optional: its cost wins only with enough stretch.
        let examples: [(String, String, Int)] = [
            ("", #"\penalty-10000 "#, 2),
            ("", #"\penalty-12000 "#, 2),
            ("", #"\penalty-10000{} "#, 2),
            ("", #"\penalty-10000\penalty10000 "#, 2),
            ("", #"\penalty-9999{} "#, 1),
            (#"\rightskip=0pt plus1fil "#, #"\penalty-9999{} "#, 2),
            ("", #"\penalty-10000\penalty-10000 "#, 3),
            ("", #"\penalty-10000\hskip2pt\penalty-10000 "#, 3),
            ("", #"\penalty-10000\hskip2pt "#, 2),
            ("", #"\penalty-10000\kern4pt\hskip2pt "#, 2),
            ("", #"\penalty-9999 "#, 1),
            (#"\rightskip=0pt plus1fil "#, #"\penalty-9999 "#, 2),
            ("", #"\penalty0 "#, 1),
            ("", #"\penalty10000 "#, 1),
            ("", #"\\"#, 2)
        ]
        for (leading, ending, count) in examples {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \#(leading)\noindent Ag\#(ending)\par
            \edef\last{\number\prevgraf/\number\prevdepth}\typeout{PFX:line=\last}
            \noindent By\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            let label = leading + ending
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:line=\(count)/\(count == 1 ? 127431 : 0)"], label)
            let runs = doc.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first { $0.text.hasPrefix("A") })
            let next = try XCTUnwrap(runs.first { $0.text.hasPrefix("B") })
            XCTAssertEqual(next.ySP - first.ySP, Int64(count * 12 * 65_536), label)
        }
    }

    func testForcedBreakRecoveredByUnhcopyStillEndsTheLine() throws {
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\parindent=0pt
        \begin{document}
        \setbox0=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
        \noindent Ag\penalty-10000 By\par
        \global\setbox1=\lastbox\unskip\unpenalty\global\setbox2=\lastbox}
        \noindent\unhcopy2\par\noindent\unhcopy1\par\noindent Z\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                    fontProfile: .computerModern, engineProfile: .dvi)
        let runs = doc.pages.flatMap(\.runs)
        let a = try XCTUnwrap(runs.first { $0.text.hasPrefix("A") })
        let b = try XCTUnwrap(runs.first { $0.text.hasPrefix("B") })
        let z = try XCTUnwrap(runs.first { $0.text.hasPrefix("Z") })
        XCTAssertEqual([b.xSP, z.xSP], [a.xSP, a.xSP])
        XCTAssertEqual(b.ySP - a.ySP, 24 * 65_536)
        XCTAssertEqual(z.ySP - b.ySP, 12 * 65_536)
    }

    func testAnEmptyLineKeepsItsSelectedPenaltyOnly() throws {
        // Checked with latex, pdflatex in DVI mode, platex and uplatex.
        for middle in ["", #"\hskip2pt"#, #"\penalty10000"#, #"\kern7pt"#, #"\hskip2pt\hskip1pt\penalty3"#] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \setbox0=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
            \noindent Ag\penalty-10000\#(middle)\penalty-10001 \par
            \global\setbox1=\lastbox\unskip\unpenalty\global\setbox2=\lastbox}
            \setbox3=\hbox{\unhcopy2\unskip\count255=\lastpenalty\typeout{PFX:pen=\the\count255}%
            \unpenalty\count255=\lastpenalty\typeout{PFX:other=\the\count255}}
            \typeout{PFX:width=\number\wd3}
            \noindent By\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:pen=-10001", "PFX:other=0", "PFX:width=0"], middle)
        }
    }

    func testFinalFillIsDiscardedAfterATerminalBreak() throws {
        // With ordinary skips the final empty line has no stretch. In
        // particular it has neither parfillskip nor the penalty before it.
        for (leading, ending, last) in [
            ("", #"\penalty-10000"#, "2/10000"),
            ("", #"\penalty-10000\penalty75"#, "3/10000"),
            (#"\parfillskip=3pt plus2fil "#, #"\penalty-10000\kern3pt"#, "2/10000"),
            (#"\rightskip=0pt plus1fil "#, #"\penalty-10000\penalty75"#, "2/0")
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \setbox0=\vbox{\hsize=35pt\relax \#(leading)\noindent Ag\#(ending)\par
            \edef\last{\number\prevgraf/\number\badness}\typeout{PFX:line=\last}
            \global\setbox1=\lastbox}
            \setbox3=\hbox{\unhcopy1\unskip\skip2=\lastskip\typeout{PFX:glue=\the\skip2}\unskip
            \count255=\lastpenalty\typeout{PFX:pen=\the\count255}}
            \noindent By\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:line=\(last)", "PFX:glue=0.0pt", "PFX:pen=0"], leading + ending)
        }
    }

    func testTerminalDiscretionaryDropsFillOnlyWithoutAPostList() throws {
        for (ending, badness) in [
            (#"\-"#, 10_000),
            (#"\discretionary{-}{}{}"#, 10_000),
            (#"\discretionary{-}{Q}{}"#, 0),
            (#"\discretionary{-}{\kern0pt}{}"#, 0),
            (#"\discretionary{-}{\hbox{}}{}"#, 0)
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \hyphenpenalty=-10000 \noindent Ag\#(ending)\par
            \edef\last{\number\prevgraf/\number\badness}\typeout{PFX:line=\last}
            \noindent By\par\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:line=2/\(badness)"], ending)
        }
    }

    func testJapaneseNewlineLeavesAnActualBoxOnTheNextPackedLine() throws {
        for (command, macro) in [(#"\\"#, true), (#"\newline "#, true), (#"\penalty-10000 "#, false)] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \begin{document}
            \setbox0=\vbox{\hsize=35pt\relax\everyhbox{\typeout{PFX:every}}
            \noindent Ag\#(command)\par\global\setbox1=\lastbox}
            \setbox3=\hbox{\unhcopy1\unskip\unskip\unpenalty\global\setbox4=\lastbox}
            \ifvoid4\typeout{PFX:void}\else\typeout{PFX:box=\number\wd4}\fi
            \noindent\copy0\copy1\par\noindent By\par\end{document}
            """#
            for profile in [BarenEngineProfile.pTeX, .dvi, .upTeX, .pdfTeX] {
                let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                            fontProfile: .computerModern, engineProfile: profile)
                let expected = macro && profile.isJapanese ? ["PFX:every", "PFX:box=0"] : ["PFX:void"]
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, expected, "\(command) \(profile)")
            }
        }
    }

    func testChosenPenaltySurvivesBeforeRightSkipWhenUnpackingALine() throws {
        // The first value after removing rightskip and the one after
        // unpenalty were checked with latex, pdflatex, platex and uplatex.
        // A nonbreakable penalty before a zero penalty makes a missing node
        // observable even though lastpenalty returns zero for an empty tail.
        let probes: [(String, Int, Int)] = [
            (#"\penalty77 "#, 77, 0),
            (#"\penalty-500\hskip2pt "#, -500, 0),
            (#"\penalty10000\penalty0 "#, 0, 10000),
            (#"\penalty77\penalty16 "#, 16, 77),
            (#"\penalty-12000\penalty22 "#, -12000, 0),
            (#"\hskip2pt\penalty77 "#, 0, 0),
        ]
        for profile in [BarenEngineProfile.dvi, .pdfTeX, .pTeX, .upTeX] {
            for unpack in [#"\unhbox"#, #"\unhcopy"#] {
                for (between, chosen, previous) in probes {
                    let source = #"""
                    \documentclass{probe}\begin{document}
                    \setbox0=\vbox{\hsize=10pt\rightskip=0pt plus1fil\pretolerance=10000\relax
                    \noindent A\#(between)B\par
                    \global\setbox1=\lastbox\unskip\unpenalty\global\setbox2=\lastbox}
                    \ifvoid2\typeout{BREAK:void}\fi
                    \setbox3=\hbox{\#(unpack)2\skip250=\lastskip\unskip\skip251=\lastskip
                    \typeout{BREAK:\the\skip250/\the\skip251}%
                    \count255=\lastpenalty\typeout{BREAK:\the\count255}\unpenalty
                    \count255=\lastpenalty\typeout{PREV:\the\count255}}
                    \noindent\box3\par\noindent\box1\par
                    \end{document}
                    """#
                    let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                fontProfile: .computerModern, engineProfile: profile)
                    XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BREAK:") || $0.hasPrefix("PREV:") },
                                   ["BREAK:0.0pt plus 1.0fil/0.0pt", "BREAK:\(chosen)", "PREV:\(previous)"],
                                   "\(profile) \(unpack) \(between)")
                    let runs = doc.pages.flatMap(\.runs)
                    XCTAssertEqual(runs.map(\.text), ["A", "B"])
                    XCTAssertEqual(Set(runs.map(\.ySP)).count, 2)
                }
            }
        }
    }

    func testUnretainedNodesStillRejectUnpackingExplicitly() throws {
        for name in ["explicit-discretionary", "automatic-hyphen", "kern-before-glue", "vertical-adjustment",
                     "inline-math"] {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains("Missing unpacked horizontal box material"), name)
            }
        }
        XCTAssertThrowsError(try compile("negative/font-boundary-kern.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Removing a font boundary kern from a horizontal list is unsupported"))
        }
    }

    func testASecondSkipStillLeavesAnUnretainedLine() throws {
        // Unlike the pinned one-skip case, \par can only remove the second
        // glue. Unpacking the remaining line requires its original list.
        let source = #"""
        \documentclass{probe}\pagestyle{empty}\begin{document}
        \setbox0=\vbox{\hsize=150pt\noindent\hskip2pt\hskip3pt\par\global\setbox1=\lastbox}
        \noindent\unhcopy1\par\noindent Z\par
        \end{document}
        """#
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                   fontProfile: .computerModern, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Missing unpacked horizontal box material"))
            }
        }
    }

    func testJapaneseParagraphListsRemainExplicitBoundariesInBothEngines() throws {
        for (profile, font) in [(BarenEngineProfile.pTeX, "jis"), (.upTeX, "upjisr-h")] {
            let source = #"\documentclass{probe}\begin{document}\jfont\ja="# + font
                + #" at10pt\setbox0=\vbox{\hsize=100pt\ja\noindent 「日」\par\global\setbox1=\lastbox}\noindent\unhcopy1\par\end{document}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                   fontProfile: .computerModern, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Missing unpacked horizontal box material"))
            }
        }
    }

    func testRightBoundaryKernIsVisibleOnlyOnceTheTextRunHasEnded() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \font\ec=ecrm1000 at10pt
        \setbox0=\hbox{\ec ''\ifdim\lastkern=0sp \typeout{K:open}\else\typeout{K:early}\fi}
        \setbox0=\hbox{\ec ''\edef\shown{\number\lastkern}\typeout{K:closed=\shown}}
        \typeout{K:width=\number\wd0}
        \setbox0=\hbox{\ec A\edef\shown{\number\lastkern}\typeout{K:A=\shown}}
        \font\smallface=ecrm1000 at1sp
        \setbox0=\hbox{\smallface ''\edef\shown{\number\lastkern}\typeout{K:tiny=\shown}}
        \noindent Z\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                    fontProfile: .computerModern)
        // Reference LaTeX expands the conditional while the word is still
        // open. Executing edef ends the run before reading the same tail.
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("K:") }, [
            "K:open", "K:closed=54600", "K:width=273000", "K:A=0", "K:tiny=0"
        ])
    }

    func testRepeatedKernReadsDoNotCloseTheRunOrSeePastGlue() throws {
        let source = #"""
        \documentclass{probe}\begin{document}
        \font\ec=ecrm1000 at10pt
        \setbox0=\hbox{\ec ''\ifdim\lastkern=0sp \else\bad\fi\ifdim\lastkern=0sp \else\bad\fi
            \relax\edef\shown{\number\lastkern}\typeout{K:later=\shown}}
        \typeout{K:later-width=\number\wd0}
        \setbox0=\hbox{\ec ''\hskip2pt\edef\shown{\number\lastkern/\number\lastskip}\typeout{K:glue=\shown}}
        \typeout{K:glue-width=\number\wd0}
        \noindent Z\par\end{document}
        """#
        let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                    fontProfile: .computerModern)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("K:") }, [
            "K:later=54600", "K:later-width=273000", "K:glue=0/131072", "K:glue-width=404072"
        ])
    }

    func testZeroDimensionFontBoundaryKernRemainsAnExplicitBoundary() throws {
        // ecrm1000's closing-quote boundary action remains a kern even when
        // its width rounds to zero at 1 sp. Do not treat it as absent.
        let source = #"\documentclass{probe}\begin{document}\font\ec=ecrm1000 at1sp\setbox0=\hbox{\ec ''\unkern}\noindent Z\par\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                               fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("Removing a font boundary kern from a horizontal list is unsupported"))
        }
    }

    func testCopiedDiscardedAndConsumedListsOwnTheCorrectWrites() throws {
        let document = try compile("04-copied-writes.tex")
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("UNBOX:") }, ["UNBOX:kept-1", "UNBOX:kept-2"])
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["AB", "AB"])
        XCTAssertTrue(try compile("10-consumed-register.tex").messages.contains("UNBOX:void"))
    }

    func testReaderScalesRepackedLineCoordinatesForFractionalMarginsAndPapers() throws {
        let baseline = try XCTUnwrap(compile("01-natural-tail.tex").pages.first)
        // Reader replaces the article's margins. Keep only positions relative
        // to its original text frame, including the original 10 pt topskip.
        let originalLeft = PageCoordinateOrigin.physicalOneInchSP + 62 * 65_536
        let originalTop = PageCoordinateOrigin.physicalOneInchSP + (16 + 12 + 25) * 65_536
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let page = try XCTUnwrap(compile("01-natural-tail.tex", reader: reader).pages.first)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.runs.map(\.texSlot), baseline.runs.map(\.texSlot))
                XCTAssertEqual(page.runs.map(\.xSP), baseline.runs.map { frame.physical(frame.left + $0.xSP - originalLeft) })
                XCTAssertEqual(page.runs.map(\.ySP), baseline.runs.map { frame.physical(frame.top + $0.ySP - originalTop) })
            }
        }
    }
}
