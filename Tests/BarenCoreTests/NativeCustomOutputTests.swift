import Foundation
import XCTest
@testable import BarenCore

final class NativeCustomOutputTests: XCTestCase {
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\raggedbottom\pagestyle{empty}
    """#
    private func compile(_ body: String, routine: String,
                         setup: String = "", reader: ReaderPageLayout? = nil) throws -> PageDocument {
        let source = #"\documentclass{probe}\makeatletter\newtoks\SavedOutput\SavedOutput=\output"#
            + setup + #"\output{"# + routine + #"}\begin{document}"# + body
            + #"\newpage\output\SavedOutput\end{document}"#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern, readerLayout: reader).document
    }

    func testOutputPacksAuxiliaryHooksWithoutShippingTheirDiscardedWrite() throws {
        let source = #"""
        \documentclass{probe}\makeatletter\def\Shade{O}\newtoks\Saved
        \long\def\replay#1\@checkend#2\clearpage#3\endgroup{%
          #1\@checkend{#2}\clearpage\typeout{PFX:flushed}%
          \Saved=\output\output{\typeout{PFX:out:\number\outputpenalty}%
            \setbox4\vbox{\def\Shade{V}#3\endgroup\typeout{PFX:restored:\Shade}}%
            \shipout\box255}%
          \hbox{}\penalty-10020 \output\Saved\typeout{PFX:outer:\Shade}}
        \AddToHook{enddocument/afterlastpage}{\write16{PFX:discard}\typeout{PFX:LAST:\Shade}}
        \AddToHook{enddocument/afteraux}{\def\Shade{A}\typeout{PFX:AUX:\Shade}}
        \AddToHook{enddocument/info}{\typeout{PFX:INFO:\Shade}}
        \AddToHook{enddocument/end}{\typeout{PFX:END:\Shade}}
        \AtEndDocument{\replay}
        \begin{document}\noindent A\write16{PFX:WRITE:\Shade}\end{document}
        """#
        let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
            maxPasses: 1, fontProfile: .computerModern).document
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:WRITE:O", "PFX:flushed", "PFX:out:-10020", "PFX:LAST:V",
                        "PFX:AUX:A", "PFX:INFO:A", "PFX:restored:V", "PFX:outer:O", "PFX:END:O"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", ""])
    }

    func testFinalOutputDrainsQueuedBreaksBeforeTheNullBox() throws {
        // Kernel enddocument/afterlastpage, with the first box shipped,
        // discarded or returned by the first invocation of the routine.
        for (first, count, pages) in [
            (#"\shipout\box255"#, 1, ["A", "X", "Y", ""]),
            (#"\setbox0\box255"#, 2, ["A", "Y", ""]),
            (#"\unvbox255"#, 2, ["A", "XY", ""])
        ] {
            let source = #"""
            \documentclass{probe}\makeatletter
            \AddToHook{enddocument/afterlastpage}{%
              \output{\typeout{PFX:o:\number\outputpenalty:\number\deadcycles:\topmark-\firstmark-\botmark}%
                \ifnum\outputpenalty=-10016 \#(first)\else\shipout\box255\fi}%
              \setbox4\vbox{\hbox{X}\penalty-10016 \mark{M}\nointerlineskip
                \hbox{Y\write16{PFX:w:Y}}\penalty-10018 }%
              \write16{PFX:front}\unvbox4 \write16{PFX:back}\typeout{PFX:queued}}
            \begin{document}\noindent A\write16{PFX:W:A}\end{document}
            """#
            let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                maxPasses: 1, fontProfile: .computerModern).document
            var expected = ["PFX:W:A", "PFX:queued", "PFX:o:-10016:1:--"]
            if first == #"\shipout\box255"# { expected.append("PFX:front") }
            expected.append("PFX:o:-10018:\(count):-M-M")
            if first == #"\unvbox255"# { expected.append("PFX:front") }
            expected += ["PFX:w:Y", "PFX:o:-1073741824:1:M-M-M", "PFX:back"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, expected, first)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, first)
        }
    }

    func testUnshippedFinalListCannotSucceedWithPendingMaterial() throws {
        for routine in [#"\unvbox255"#, #"\setbox0\box255"#] {
            let source = #"""
            \documentclass{probe}
            \AddToHook{enddocument/afterlastpage}{%
              \output{\#(routine)}\setbox4\vbox{\hbox{X}}\unvbox4}
            \begin{document}A\end{document}
            """#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": initial], maxPasses: 1, fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("Repeated custom output at document end"), "\($0)")
            }
        }
    }

    func testUnboxingBehindAWriteWaitsForTheNextPageBuilderTrigger() throws {
        // A leading write belongs to the first page, even when an unvcopy
        // is followed immediately by unboxing the same register.
        let write = #"\write16{PFX:front}"#
        let color = #"\special{color push rgb 0 0 0}\special{color pop}"#
        for prefix in [write, write + color, color] {
            let doc = try compile(#"""
            \setbox4\vbox{\hbox{X}\penalty-10016 \mark{M}\nointerlineskip
              \hbox{Y\write16{PFX:Y}}\penalty-10018 }%
            \#(prefix)\unvcopy4 \unvbox4 \typeout{PFX:queued}\hbox{A}
            """#, routine: #"\typeout{PFX:o:\number\outputpenalty}\shipout\box255"#)
            var expected = ["PFX:queued", "PFX:o:-10016"]
            if prefix != color { expected.append("PFX:front") }
            expected += ["PFX:o:-10018", "PFX:Y", "PFX:o:-10016", "PFX:o:-10018", "PFX:Y", "PFX:o:-10000"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, expected, prefix)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["X", "Y", "X", "Y", "A"], prefix)
        }
    }

    func testPackedInterlinePenaltiesOnlyTriggerOutputWhenUnboxed() throws {
        let document = try compile(#"""
        \parindent=0pt\parskip=0pt
        \setbox2=\vbox{\rightskip=0pt plus1fil\pretolerance10000\clubpenalty0\widowpenalty0
        \interlinepenalty=-10018\relax \noindent A\penalty-10000 B\penalty-10000 C\par}
        \typeout{PFX:s=\number\wd2/\number\ht2/\number\dp2}
        \noindent X\par \unvcopy2\unvbox2
        \noindent Z\par
        """#, routine: #"\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#)
        // latex, pdflatex in DVI mode, platex and uplatex.
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:s=22609920/2020692/0", "PFX:o=-10018", "PFX:o=-10018",
                        "PFX:o=-10018", "PFX:o=-10018", "PFX:o=-10000"])
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["XA", "B", "CA", "B", "CZ"])
    }

    func testCustomOutputReceivesSpecialVerticalAndComputedInterlinePenalties() throws {
        let document = try compile(#"""
        \interlinepenalty=-10018 \clubpenalty=0 \widowpenalty=0
        \noindent A\penalty-10000 B\par
        \penalty-10004 \noindent C\par
        """#, routine: #"\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:o=-10018", "PFX:o=-10004", "PFX:o=-10000"])
        XCTAssertEqual(document.pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "C"])
    }

    func testSingleUnboxedCutKeepsTheFollowingLineOnTheSameBuilder() throws {
        let routine = #"\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#
        for gap in [#"\vskip3pt "#, #"\kern3pt "#, ""] {
            let doc = try compile(#"""
            \setbox2=\vbox{\noindent B\par}
            \setbox0=\vbox{\unvcopy2\#(gap)\hbox{g}\penalty-10018\unvcopy2\#(gap)\hbox{k}}
            \noindent C\par\unvbox0\typeout{PFX:queued}\noindent Z\par
            """#, routine: routine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:queued", "PFX:o=-10018", "PFX:o=-10000"], gap)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["CBg", "BkZ"], gap)
            let extra: Int64 = gap.isEmpty ? 0 : 3 * 65_536
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) },
                           [[5_391_647, 5_839_475, 6_121_643 + extra],
                            [5_391_647, 6_050_648 + extra, 6_837_080 + extra]], gap)
        }
    }

    func testFirstUnboxedListKeepsSpacingAndTailBreaks() throws {
        let setup = #"\count170=0\relax"#
        let output = #"\global\advance\count170 by1\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#
        func check(_ item: String, afterBreak: String, texts: [String], below: [Int64]) throws {
            let body = #"""
            \parindent=0pt\setbox2=\vbox{\noindent Ag\write16{PFX:w=\the\count170}\par}
            \setbox0=\vbox{\#(item)\penalty-10018\#(afterBreak)\#(item)\penalty-10019\#(item)\penalty-10020}
            \noindent C\par\unvbox0\noindent Z\par
            """#
            let doc = try compile(body, routine: output, setup: setup)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:o=-10018", "PFX:w=1", "PFX:o=-10019", "PFX:w=2",
                            "PFX:o=-10020", "PFX:w=3", "PFX:o=-10000"], item)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, texts, item)
            let rows = [[5_391_647, 5_839_475, 5_839_475], [5_391_647, 5_391_647],
                        [5_391_647, 5_391_647], [5_391_647]] as [[Int64]]
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) },
                           rows.enumerated().map { i, row in i < below.count ? row + [below[i]] : row }, item)
        }
        try check(#"\unvcopy2"#, afterBreak: #"\vskip2pt "#, texts: ["CAg", "Ag", "Ag", "Z"], below: [])
        try check(#"\unvcopy2\vskip3pt \hbox{g}"#, afterBreak: "", texts: ["CAgg", "Agg", "Agg", "Z"],
                  below: [6_445_682, 6_374_687, 6_374_687])
        try check(#"\unvcopy2\kern3pt \hbox{k}"#, afterBreak: "", texts: ["CAgk", "Agk", "Agk", "Z"],
                  below: [6_618_625, 6_502_118, 6_502_118])
    }

    func testAdjacentUnboxesAfterALinePreserveSpacingRulesAndStreams() throws {
        let routine = #"\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#
        let cases: [(String, [Int64])] = [
            (#"\vskip1pt\hbox{X}"#, [5_391_647, 5_905_011, 6_691_443]),
            (#"\kern2pt \hbox{X}"#, [5_391_647, 5_970_547, 6_756_979]),
            (#"\hbox{X}\vfil\hbox{Y}"#, [5_391_647, 5_839_475, 23_310_281, 24_096_713]),
            (#"\hbox{X}\vskip3pt"#, [5_391_647, 5_839_475, 6_822_515]),
            (#"\hrule\hbox{X}"#, [5_391_647, 5_865_689, 6_652_121]),
            (#"\hbox{X\closeout11}"#, [5_391_647, 5_839_475, 6_625_907]),
            (#"\closeout11\hbox{X}"#, [5_391_647, 5_839_475, 6_625_907])
        ]
        for (next, expected) in cases {
            let body = #"""
            \setbox0=\vbox{\hbox{A}\penalty-10000\hbox{B}}
            \setbox1=\vbox{\#(next)}
            \noindent C\par\unvbox0\unvbox1\typeout{PFX:queued}\noindent Z\par
            """#
            let doc = try compile(body, routine: routine)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:queued", "PFX:o=-10000", "PFX:o=-10000"], next)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) }, [[5_391_647, 5_839_475], expected], next)
            XCTAssertEqual(doc.pages.last?.rules.map(\.heightSP), next.hasPrefix(#"\hrule"#) ? [26_214] : [], next)
        }
    }

    func testAdjacentUnboxesKeepDeferredStreamsAndLeaderTiles() throws {
        for (next, file) in [
            (#"\hbox{X\openout5=side.dat \write5{held}\closeout5}"#, "held\n"),
            (#"\openout5=side.dat \write5{direct}\closeout5\hbox{X}"#, "direct\n"),
            (#"\openout5=side.dat \hbox{X\write5{held}}\closeout5"#, "held\n")
        ] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \makeatletter\newtoks\SavedOutput\SavedOutput=\output
            \output{\typeout{PFX:o=\number\outputpenalty}\shipout\box255}
            \begin{document}
            \setbox0=\vbox{\hbox{A}\penalty-10000\hbox{B}}
            \setbox1=\vbox{\#(next)}
            \noindent C\par\unvbox0\unvbox1\typeout{PFX:queued}\noindent Z\par
            \newpage\output\SavedOutput\end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                  maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:queued", "PFX:o=-10000", "PFX:o=-10000"], next)
            XCTAssertEqual(result.auxiliary.files["side.dat"], file, next)
        }
        let body = #"""
        \setbox0=\vbox{\hbox{A}\penalty-10000\hbox{B}}
        \setbox1=\vbox{\hbox{X}\leaders\hbox{L}\vskip31pt\nointerlineskip\hbox{Y}}
        \noindent C\par\unvbox0\unvbox1\noindent Z\par
        """#
        let doc = try compile(body, routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["CA", "BXLLLLYZ"])
        XCTAssertEqual(doc.pages.last?.runs.map(\.ySP),
                       [5_391_647, 5_839_475, 6_527_599, 6_975_427, 7_423_255, 7_871_083, 8_318_919, 9_105_351])
    }

    func testUnboxedKernBeforeBaselineGlueBreaksBeforeTheKern() throws {
        let body = #"""
        \setbox2=\vbox{\noindent B\par}
        \setbox0=\vbox{\unvcopy2\kern3pt \hbox{g}\penalty-10018\unvcopy2\kern3pt \hbox{k}}
        \noindent C\par\unvbox0\vsize=13pt\relax\noindent Z\par
        """#
        let doc = try compile(body, routine: #"\typeout{PFX:o=\number\outputpenalty}\shipout\box255"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                       ["PFX:o=-10018", "PFX:o=10000", "PFX:o=10000", "PFX:o=-10000"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["CBg", "B", "k", "Z"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.ySP) },
                       [[5_391_647, 5_839_475, 6_318_251], [5_391_647], [5_391_647], [5_391_647]])
    }

    func testUnboxedParagraphWritesFollowEveryForcedPage() throws {
        let setup = #"\count170=0\relax"#
        let output = #"\global\advance\count170 by1\typeout{PFX:o:\number\outputpenalty:\the\count170}"#
        let boxes = #"""
        \parindent=0pt
        \setbox2=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
        \parshape=1 -1.25pt 29pt \noindent Ag\write16{PFX:box=\the\count170}\par}
        \setbox0=\vbox{\unvcopy2\penalty-10018\unvcopy2\penalty-10019\unvcopy2}
        \noindent C\par
        """#
        func check(_ input: String, _ routine: String, pages: [String], trace: [String]) throws {
            let doc = try compile(boxes + input + #"\noindent Z\par"#, routine: output + routine, setup: setup)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, trace)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages)
            for page in doc.pages {
                let positions = page.runs.filter { $0.text.hasPrefix("A") }.map(\.xSP)
                XCTAssertEqual(positions, Array(repeating: Int64(4_654_367), count: positions.count))
            }
        }
        let first = "PFX:o:-10018:1", second = "PFX:o:-10019:2", last = "PFX:o:-10000:3"
        try check(#"\unvbox0"#, #"\shipout\box255"#, pages: ["CAg", "Ag", "AgZ"],
                  trace: [first, "PFX:box=1", second, "PFX:box=2", last, "PFX:box=3"])
        try check(#"\unvbox0"#, #"\count170=3\shipout\copy255\count170=7\shipout\box255"#,
                  pages: ["CAg", "CAg", "Ag", "Ag", "AgZ", "AgZ"],
                  trace: [first, second, last].flatMap { [$0, "PFX:box=3", "PFX:box=7"] })
        try check(#"\unvcopy0\unvbox0"#, #"\shipout\box255"#, pages: ["CAg", "Ag", "AgAg", "Ag", "AgZ"],
                  trace: [first, "PFX:box=1", second, "PFX:box=2", "PFX:o:-10018:3", "PFX:box=3",
                          "PFX:box=3", "PFX:o:-10019:4", "PFX:box=4", "PFX:o:-10000:5", "PFX:box=5"])
    }

    func testUnboxedFileWritesAreExpandedAtShipoutOrDiscardedWithThePage() throws {
        for (finish, expected) in [(#"\shipout\box255"#, "box=1\nbox=2\nbox=3\n"), (#"\setbox7=\box255"#, "")] {
            let source = #"""
            \documentclass{probe}\pagestyle{empty}\parindent=0pt
            \makeatletter\newtoks\SavedOutput\SavedOutput=\output
            \count170=0\relax
            \output{\global\advance\count170 by1\typeout{PFX:o=\number\outputpenalty}\#(finish)}
            \begin{document}
            \immediate\openout5=side.dat
            \setbox2=\vbox{\hsize=35pt\rightskip=0pt plus1fil\pretolerance=10000\relax
            \noindent Ag\write5{box=\the\count170}\par}
            \setbox0=\vbox{\unvcopy2\penalty-10018\unvcopy2\penalty-10019\unvcopy2}
            \noindent C\par\unvbox0\noindent Z\par
            \newpage\output\SavedOutput
            \noindent Kept\par\newpage\immediate\closeout5\end{document}
            """#
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                  maxPasses: 1, fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:o=-10018", "PFX:o=-10019", "PFX:o=-10000"], finish)
            XCTAssertEqual(result.auxiliary.files["side.dat"], expected, finish)
            XCTAssertFalse(result.document.messages.contains { $0.contains("box=") }, finish)
            XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() },
                           expected.isEmpty ? ["Kept"] : ["CAg", "Ag", "AgZ", "Kept"], finish)
        }
    }

    func testAdjacentUnboxesPreserveSingleAndRepeatedPageBreaks() throws {
        let ping = #"\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0"#
        let cut = #"\penalty-10016 "#
        let packet = ping + cut + ping + #"\mark{M}\penalty-10018 "#
            + #"\setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019 "#
        let routine = #"\typeout{PFX:o:\number\outputpenalty}\shipout\box255"#
        // Actual TeX keeps a second list behind the unboxed cuts, including
        // when it is empty or has no forced break of its own.
        let following = [("", ["K"]), (#"\mark{B}"#, ["K"]), (#"\hbox{X}"#, ["XK"]),
                         (#"\hbox{Y}\penalty-10017 "#, ["Y", "K"])]
        for first in [cut, ping + cut, packet] {
            for (next, suffix) in following {
                let body = #"\setbox4\vbox{"# + first + #"}\setbox5\vbox{"# + next + "}"
                    + #"\noindent A\par\unvbox4 \unvbox5\noindent K\par"#
                let doc = try compile(body, routine: routine)
                var penalties = [-10016]
                var pages = ["A"]
                if first == packet {
                    penalties += [-10018, -10019]
                    pages += ["", ""]
                }
                if suffix.count == 2 { penalties.append(-10017) }
                pages += suffix
                penalties.append(-10000)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                               penalties.map { "PFX:o:\($0)" }, next)
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, pages, next)
                for page in doc.pages where !page.runs.isEmpty {
                    let baseline: [Int64] = page.runs.count == 2 ? [5_391_647, 6_178_079] : [5_391_647]
                    XCTAssertEqual(page.runs.map(\.ySP), baseline, next)
                }
            }
        }
    }

    func testInterboxSpacingAfterPendingUnboxedBreaks() throws {
        let ping = #"\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0"#
        let packet = ping + #"\penalty-10016 "# + ping + #"\mark{M}\penalty-10018 "#
            + #"\setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019 "#
        let routine = #"\typeout{PFX:o:\number\outputpenalty}\shipout\box255"#
        func following(_ next: String, copy: Bool = false) throws -> PageDocument {
            let body = #"\setbox4\vbox{"# + packet + #"}\setbox5\vbox{"# + next + "}"
                + #"\noindent A\par\unvbox4 "# + (copy ? #"\unvcopy5"# : #"\unvbox5"#)
                + #"\typeout{PFX:queued}\noindent K\par"#
            return try compile(body, routine: routine)
        }
        // Original TeX DVI origins in sp. X and Y already have their glue
        // inside the vbox, including the ordinary implicit baselineskip.
        let pairs: [(String, Int64)] = [
            ("", 6_178_079),
            (#"\vskip0pt\nointerlineskip"#, 5_839_475),
            (#"\vskip2pt\nointerlineskip"#, 5_970_547),
            (#"\vskip-2pt\nointerlineskip"#, 5_708_403),
            (#"\vskip1pt plus1pt minus1pt\nointerlineskip"#, 5_905_011),
            (#"\kern1pt\nointerlineskip"#, 5_905_011),
            (#"\kern0pt\nointerlineskip"#, 5_839_475),
            (#"\kern-2pt\nointerlineskip"#, 5_708_403)
        ]
        for (gap, y) in pairs {
            let doc = try following(#"\hbox{X}"# + gap + #"\hbox{Y}"#, copy: gap.isEmpty)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                "PFX:queued", "PFX:o:-10016", "PFX:o:-10018", "PFX:o:-10019", "PFX:o:-10000"
            ], gap)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "XYK"], gap)
            XCTAssertEqual(doc.pages.last?.runs.map(\.ySP), [5_391_647, y, y + 786_432], gap)
        }
        // Do not silently ignore a leader, stretch at infinite order, or
        // change the contribution-list tail into a processed page node.
        for next in [#"\hbox{X}\vfil\nointerlineskip\hbox{Y}"#,
                     #"\hbox{X}\leaders\hbox{L}\vskip2pt\nointerlineskip\hbox{Y}"#,
                     #"\vskip1pt\hbox{X}"#, #"\hbox{X}\kern1pt"#] {
            XCTAssertThrowsError(try following(next)) { error in
                XCTAssertTrue(String(describing: error).contains("Outer vertical unboxing with pending"), "\(next): \(error)")
            }
        }
    }

    func testQueuedGlueAndPenaltiesKeepEachCopiedWriteOnItsOwnPage() throws {
        let ping = #"\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0"#
        let packet = ping + #"\penalty-10016 "# + ping + #"\mark{M}\penalty-10018 "#
            + #"\setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019 "#
        let setup = #"\count170=0\relax\def\Stamp{before}"#
        let routine = #"\global\advance\count170 by1\typeout{PFX:o:\number\outputpenalty:\the\count170}\shipout\box255"#
        let write = #"\write16{PFX:w:\Stamp:\the\count170}"#
        let next = #"\hbox{X}\vskip0pt\vskip2pt\nointerlineskip\hbox{Y"# + write
            + #"}\penalty200 \vskip1pt\nointerlineskip\hbox{Z}"#
        func following(_ list: String, _ command: String, fourth: String? = nil) throws -> PageDocument {
            let body = #"\setbox4\vbox{"# + packet + #"}\setbox5\vbox{"# + list
                + #"}\noindent A\par\unvbox4 "# + command
                + #"\typeout{PFX:queued}\def\Stamp{after}\noindent K\par"#
            let output = fourth.map { action in
                routine.replacingOccurrences(of: #"\shipout\box255"#,
                    with: #"\ifnum\count170=4\relax "# + action + #"\else\shipout\box255\fi"#)
            } ?? routine
            return try compile(body, routine: output, setup: setup)
        }
        let lead = ["PFX:queued", "PFX:o:-10016:1", "PFX:o:-10018:2", "PFX:o:-10019:3"]
        // LaTeX DVI positions, with both copies on the same page.
        let twice = try following(next, #"\unvcopy5\unvbox5"#)
        XCTAssertEqual(twice.messages.filter { $0.hasPrefix("PFX:") },
                       lead + ["PFX:o:-10000:4", "PFX:w:after:4", "PFX:w:after:4"])
        XCTAssertEqual(twice.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "XYZXYZK"])
        XCTAssertEqual(twice.pages.last?.runs.map(\.ySP),
                       [5_391_647, 5_970_547, 6_483_911, 6_931_739, 7_510_639, 8_024_003, 8_810_435])

        // A break at the glue must discard both skips. The penalty between
        // Y and Z still names the next break, once for each occurrence.
        let split = try following(next, #"\unvcopy5\unvbox5\vsize=13pt\relax"#)
        XCTAssertEqual(split.messages.filter { $0.hasPrefix("PFX:") }, lead + [
            "PFX:o:10000:4", "PFX:o:200:5", "PFX:w:after:5", "PFX:o:10000:6",
            "PFX:o:200:7", "PFX:w:after:7", "PFX:o:10000:8", "PFX:o:-10000:9"
        ])
        XCTAssertEqual(split.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "X", "Y", "ZX", "Y", "Z", "K"])
        XCTAssertEqual(try XCTUnwrap(split.pages.dropFirst(5).first).runs.map(\.ySP), [5_391_647, 5_839_475])

        let deep = try following(#"\hbox{X}\vskip2pt\nointerlineskip\hbox{Y"# + write
                                 + #"\vrule depth3pt width0pt}"#, #"\unvbox5"#)
        XCTAssertEqual(deep.messages.filter { $0.hasPrefix("PFX:") }, lead + ["PFX:o:-10000:4", "PFX:w:after:4"])
        XCTAssertEqual(deep.pages.last?.runs.map(\.ySP), [5_391_647, 5_970_547, 6_953_587])

        let stretch = try following(#"\hbox{X}\vskip1pt plus2pt minus1pt\vskip2pt plus1pt\nointerlineskip\hbox{Y"#
            + write + #"}\vskip2pt plus1pt\penalty-10020 \nointerlineskip\hbox{Z}"#, #"\unvbox5\vsize=25pt\relax"#)
        XCTAssertEqual(stretch.messages.filter { $0.hasPrefix("PFX:") },
                       lead + ["PFX:o:-10020:4", "PFX:w:after:4", "PFX:o:-10000:5"])
        XCTAssertEqual(stretch.pages.dropFirst(3).map { $0.runs.map(\.ySP) },
                       [[5_391_647, 6_191_732], [5_391_647, 6_178_079]])

        // A write belongs to the physical page, even if the routine
        // discards box255 or returns it to the contribution list.
        for (action, trace) in [
            (#"\setbox7=\box255"#, ["PFX:o:-10000:5"]),
            (#"\unvbox255"#, ["PFX:o:10000:5", "PFX:o:10000:6", "PFX:w:after:6", "PFX:o:-10000:7"])
        ] {
            let changed = try following(next, #"\unvbox5\vsize=22pt\relax"#, fourth: action)
            XCTAssertEqual(changed.messages.filter { $0.hasPrefix("PFX:") }, lead + ["PFX:o:200:4"] + trace)
        }

        let empty = try following(next + #"\hbox{}"#, #"\unvbox5"#)
        XCTAssertEqual(empty.pages.last?.runs.map(\.ySP), [5_391_647, 5_970_547, 6_483_911, 8_056_775])
        for unsupported in [next + #"\vskip1pt\penalty200 "#,
                            next + #"\hbox{\closeout1}"#, next + #"\hbox{\openout1=a.txt }"#] {
            XCTAssertThrowsError(try following(unsupported, #"\unvbox5"#)) { error in
                XCTAssertTrue(String(describing: error).contains("Outer vertical unboxing with pending"), "\(error)")
            }
        }
    }

    func testNaturalBreakAndReturnAfterPendingInterboxSpacing() throws {
        let ping = #"\setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0"#
        let packet = ping + #"\penalty-10016 "# + ping + #"\mark{M}\penalty-10018 "#
            + #"\setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019 "#
        func body(_ space: String) -> String {
            // Do not inherit a class-dependent value in the scratch count.
            #"\count170=0\relax\setbox4\vbox{"# + packet
                + #"}\setbox5\vbox{\hbox{X}"# + space + #"\nointerlineskip\hbox{Y}}"#
                + #"\noindent A\par\unvbox4 \unvbox5\vsize=13pt\relax"#
                + #"\typeout{PFX:queued}\noindent K\par"#
        }
        let skip = #"\vskip2pt plus1pt "#
        let cut = #"\typeout{PFX:o:\number\outputpenalty}\shipout\box255"#
        let lead = ["PFX:queued", "PFX:o:-10016", "PFX:o:-10018", "PFX:o:-10019"]
        let glue = try compile(body(skip), routine: cut)
        let kern = try compile(body(#"\kern1pt "#), routine: cut)
        XCTAssertEqual(glue.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "X", "Y", "K"])
        XCTAssertEqual(kern.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "XY", "K"])
        XCTAssertEqual(glue.messages.filter { $0.hasPrefix("PFX:") },
                       lead + ["PFX:o:10000", "PFX:o:10000", "PFX:o:-10000"])
        XCTAssertEqual(kern.messages.filter { $0.hasPrefix("PFX:") },
                       lead + ["PFX:o:10000", "PFX:o:-10000"])
        XCTAssertEqual(kern.pages[3].runs.map(\.ySP), [5_391_647, 5_905_011])
        let returning = #"""
        \typeout{PFX:o:\number\outputpenalty:\the\count170}%
        \ifnum\outputpenalty=10000\relax
          \ifnum\count170=0\relax\global\count170=1\typeout{PFX:RETURN}\unvbox255\else\shipout\box255\fi
        \else\shipout\box255\fi
        """#
        let returned = try compile(body(skip), routine: returning)
        XCTAssertEqual(returned.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:queued", "PFX:o:-10016:0", "PFX:o:-10018:0", "PFX:o:-10019:0", "PFX:o:10000:0",
            "PFX:RETURN", "PFX:o:10000:1", "PFX:o:10000:1", "PFX:o:-10000:1"
        ])
        XCTAssertEqual(returned.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", "X", "Y", "K"])
        for page in returned.pages where !page.runs.isEmpty {
            XCTAssertEqual(page.runs.map(\.xSP), [4_736_287])
            XCTAssertEqual(page.runs.map(\.ySP), [5_391_647])
        }
    }

    func testUnboxedForcedBreaksWaitForTheNextNativePageBuilderTrigger() throws {
        // TeX splices this entire list without building the page. In particular
        // the first break must not divert later boxes to a second page builder.
        let setup = #"\def\GotIt{no}"#
        let routine = #"""
        \typeout{PFX:o:\number\outputpenalty:\topmark/\firstmark/\botmark}%
        \shipout\box255\ifnum\outputpenalty=-10019\relax\gdef\GotIt{yes}\fi
        """#
        let prefix = #"""
        \noindent A\par
        \setbox0\vbox{%
          \setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0\penalty-10016
          \setbox0\vbox to1986sp{\vfil}\nointerlineskip\copy0\mark{M}\penalty-10018
          \setbox2\hbox{}\dp2=2pt\ht2=-2pt\nointerlineskip\box2\penalty-10019
        }\unvbox0\typeout{PFX:post:\GotIt}
        """#
        let outputs = ["PFX:o:-10016://", "PFX:o:-10018:/M/M", "PFX:o:-10019:M/M/M"]
        for (next, delayed, text, baseline) in [
            (#"\hbox{D}"#, false, "DK", 6_178_079),
            (#"\penalty0 "#, false, "K", 5_391_647),
            (#"\noindent C\par"#, false, "CK", 6_178_079),
            (#"\vskip1pt "#, true, "K", 5_391_647),
            (#"\hrule height1pt\relax "#, true, "K", 5_839_475),
        ] {
            let body = prefix + next + #"\typeout{PFX:later:\GotIt}\noindent K\par"#
            let doc = try compile(body, routine: routine, setup: setup)
            let middle = delayed ? ["PFX:later:no"] + outputs : outputs + ["PFX:later:yes"]
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:post:no"] + middle + ["PFX:o:-10000:M/M/M"], next)
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "", "", text], next)
            XCTAssertEqual(doc.pages.last?.runs.last?.ySP, Int64(baseline), next)
        }

        // Read the list before the next builder trigger, not from inside
        // write expansion (where TeX exposes a temporary empty list).
        let tail = #"\edef\Observed{PFX:tail:\number\lastnodetype/\number\lastpenalty/\number\prevdepth}\typeout{\Observed}"#
        for (change, expected, retained) in [
            (#"\unpenalty"#, "1/0/0", false),
            (#"\unpenalty\unpenalty"#, "1/0/0", false),
            (#"\vskip3pt "#, "11/0/0", true),
            (#"\vskip3pt\unskip"#, "13/-10019/0", true),
            (#"\kern5pt\relax "#, "12/0/0", true),
            (#"\hrule height1pt\relax "#, "3/0/-65536000", true),
            (#"\prevdepth=7pt\relax "#, "13/-10019/458752", true),
        ] {
            let body = prefix + tail + change + tail + #"\typeout{PFX:later:\GotIt}\noindent K\par"#
            let doc = try compile(body, routine: routine, setup: setup)
            let start = ["PFX:post:no", "PFX:tail:13/-10019/0", "PFX:tail:" + expected, "PFX:later:no"]
            let rest = retained ? outputs : Array(outputs.dropLast())
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           start + rest + ["PFX:o:-10000:M/M/M"], change)
        }

        // The first routine returns an unboxed page and more material. It
        // must run ahead of the second contribution, not after the list.
        let outputMarks = #"\typeout{PFX:o:\number\outputpenalty:\topmark/\firstmark/\botmark}"#
        let nextPage = #"\noindent C\par\noindent K\par"#
        let returning = outputMarks
            + #"\ifnum\outputpenalty=-10016\relax\unvbox255\hbox{R}\mark{S}\else\shipout\box255\fi"#
        let returned = try compile(prefix + nextPage, routine: returning, setup: setup)
        XCTAssertEqual(returned.pages.map { $0.runs.map(\.text).joined() }, ["AR", "", "CK"])
        XCTAssertEqual(returned.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:post:no", outputs[0], "PFX:o:-10018:/S/M", outputs[2], "PFX:o:-10000:M/M/M"
        ])
        let nested = outputMarks
            + #"\ifnum\outputpenalty=-10018\relax\unvbox255\mark{X}\hbox{Y}\penalty-10022 \else\shipout\box255\fi"#
        let reentered = try compile(prefix + nextPage, routine: nested, setup: setup)
        XCTAssertEqual(reentered.pages.map { $0.runs.map(\.text).joined() }, ["A", "Y", "", "CK"])
        XCTAssertEqual(reentered.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:post:no", outputs[0], outputs[1], "PFX:o:-10022:M/M/X",
            "PFX:o:-10019:X/X/X", "PFX:o:-10000:X/X/X"
        ])

        let depth = #"\edef\Keep{PFX:depth:\number\prevdepth}\typeout{\Keep}"#
        for (list, expected) in [
            (prefix + #"\prevdepth=7pt\relax "#, "458752"),
            (prefix.replacingOccurrences(of: #" A\par"#, with: #" g\par"#), "127431")
        ] {
            let body = list + depth + #"\penalty0\relax "# + depth + #"\noindent K\par"#
            let doc = try compile(body, routine: routine, setup: setup)
            let marker = "PFX:depth:" + expected
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:post:no", marker] + outputs + [marker, "PFX:o:-10000:M/M/M"])
        }

        // Outer lastbox is not modeled. Never steal the preceding line or
        // silently report a void register when the contribution has a box.
        for suffix in [#"\unpenalty"#, ""] {
            XCTAssertThrowsError(try compile(prefix + suffix + #"\setbox4=\lastbox\noindent K\par"#,
                                             routine: routine, setup: setup)) { error in
                XCTAssertTrue(String(describing: error).contains("Removing the last box in vertical mode"))
            }
        }
    }

    func testChangedInsertionModeReachesTheUnselectedSuffix() throws {
        let setup = #"""
        \def\chapterNote#1{\insert\footins{\hbox{#1\write16{PFX:SHIP:#1/\thepage}}}}
        \def\footnoterule{\kern-3pt\hrule width36pt height1pt\kern2pt}
        \skip\footins=10pt \dimen\footins=100pt \holdinginserts=1\relax
        """#
        let routine = #"\typeout{PFX:first:\number\outputpenalty:\the\holdinginserts}"#
            + #"\global\output\SavedOutput\global\holdinginserts=0\relax"#
        // The note is already on the contribution list when the builder
        // chooses the earlier penalty. It belongs to the following page.
        let body = #"\global\vsize=31pt \global\@colht=\vsize \global\@colroom=\vsize "#
            + #"\noindent A\par\penalty-500 \noindent B\chapterNote{X}\par\noindent C\par\noindent D\par"#
        let doc = try compile(body, routine: routine + #"\shipout\box255"#, setup: setup)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "BX", "CD"])
        XCTAssertEqual(doc.pages.flatMap(\.runs).map(\.ySP), [5_391_647, 8_865_055, 9_968_243, 8_865_055, 9_651_487])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:first:-500:1", "PFX:SHIP:X/1"])

        // A selected insertion must not disappear when the routine
        // returns the column. That ownership transfer is still unsupported.
        XCTAssertThrowsError(try compile(#"\noindent A\chapterNote{X}\newpage\noindent B"#,
                                         routine: routine + #"\unvbox255"#, setup: setup)) {
            XCTAssertTrue(String(describing: $0).contains("footnote insertion has no native column node handoff"), "\($0)")
        }
    }

    func testDetachedFloatSkipAssignmentsDoNotMoveSubsequentStockFloats() throws {
        func positions(_ placement: String, base: Int, local: Bool) throws -> [Int64] {
            let setup = #"""
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \@fptop=\#(base)pt\textfloatsep=\#(base)pt\relax
            """#
            let body = #"\noindent A\newpage\begin{figure}[\#(placement)]\noindent F\end{figure}\noindent B\clearpage"#
            let change = local ? #"\@fptop=51pt\textfloatsep=61pt"# : ""
            let routine = change + #"\global\output\SavedOutput\shipout\box255"#
            let pages = try compile(body, routine: routine, setup: setup).pages
            XCTAssertEqual(pages.map { $0.runs.map(\.text).joined() }, placement == "p" ? ["A", "B", "F"] : ["A", "FB"])
            return pages.flatMap(\.runs).map(\.ySP)
        }

        // A float page reads @fptop, while a top float displaces the text
        // below it by textfloatsep. Check that both controls are observable.
        for placement in ["p", "t"] {
            let reference = try positions(placement, base: 2, local: false)
            XCTAssertEqual(try positions(placement, base: 2, local: true), reference)
            let shifted = try positions(placement, base: 32, local: false)
            XCTAssertEqual(try XCTUnwrap(shifted.last) - XCTUnwrap(reference.last), 30 * 65_536)
        }
    }

    func testOutputReadsMarginKernsFromLastBoxInThePage() throws {
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            for (fill, right) in [("0pt", "-2.0pt"), ("0pt plus 1fil", "0pt")] {
                let source = #"""
                \documentclass{probe}\makeatletter
                \newtoks\SavedOutput\SavedOutput=\output
                \output{\shipout\vbox{\unvbox255\setbox9=\lastbox
                  \typeout{PFX:\leftmarginkern9/\rightmarginkern9}\box9}}
                \begin{document}
                \parfillskip=\#(fill) \lpcode\font65=125 \rpcode\font46=200 \pdfprotrudechars=2
                \noindent A B.\par\penalty-10020
                \output\SavedOutput\end{document}
                """#
                let doc = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                    maxPasses: 1, fontProfile: .computerModern, engineProfile: profile).document
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:-1.25pt/" + right])
                XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB."])
            }
        }
    }

    func testFirstUseOfATinyFontInsideCustomOutputRetainsTheDefaultHyphen() throws {
        let doc = try compile(#"\noindent A\newpage\noindent B"#, routine: #"""
        \setbox0=\hbox{\fontsize{5}{6}\selectfont\typeout{SLOT=\the\hyphenchar\font}X}%
        \shipout\vbox{\box0\unvbox255}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SLOT=") }, ["SLOT=45", "SLOT=45"])
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["XA", "XB"])
        XCTAssertEqual(doc.pages.map { $0.runs.first?.sizeSP }, [327680, 327680])
        XCTAssertEqual(doc.pages.map { $0.runs.last?.sizeSP }, [655360, 655360])
    }

    func testRunningHeadCannotSilentlyChangeBodyExpansionCodes() throws {
        let source = #"""
        \documentclass{probe}\makeatletter
        \font\F=cmr10
        \def\ps@fields{\ps@empty\def\@oddhead{\efcode\F65=0\relax X\hfil}\let\@evenhead\@oddhead}
        \pagestyle{fields}
        \begin{document}\noindent A\newpage\noindent B\end{document}
        """#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                              fontProfile: .computerModern, engineProfile: .dvi)) {
            XCTAssertTrue(String(describing: $0).contains("running page material"), "\($0)")
        }
    }

    func testRunningHeadAndColumnHelperKeepNewTinyFontAvailableToBodyText() throws {
        let label = #"\fontsize{5}{6}\selectfont\typeout{PFX:S=\the\hyphenchar\font}Z"#
        let header = #"\def\ps@fields{\ps@empty\def\@oddhead{\#(label)\hfil}\let\@evenhead\@oddhead}\pagestyle{fields}"#
        let wrapper = #"\let\saved\@makecol\def\@makecol{\saved\setbox\@outputbox\vbox{\hbox{\#(label)}\box\@outputbox}}"#
        for setup in [header, wrapper] {
            let source = #"""
            \documentclass{probe}\makeatletter
            \#(setup)
            \begin{document}
            \noindent A\newpage\noindent B\newpage
            {\noindent \fontsize{5}{6}\selectfont\typeout{PFX:body=\the\hyphenchar\font}C\par}
            \noindent D\end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:S=45", "PFX:S=45", "PFX:body=45", "PFX:S=45"])
            XCTAssertEqual(doc.pages.map { $0.runs.first { $0.text == "Z" }?.sizeSP }, [327680, 327680, 327680])
            XCTAssertEqual(doc.pages.last?.runs.first { $0.text == "C" }?.sizeSP, 327680)
            XCTAssertEqual(doc.pages.last?.runs.first { $0.text == "D" }?.sizeSP, 655360)
        }
    }

    func testOnlyNewlyLoadedFontsCanAddAnExplicitDefaultHyphenSlot() {
        let known = FontInstance(name: "cmr10", size: 655360)
        let new = FontInstance(name: "cmr5", size: 327680)
        let initial = OutputFontHyphenation(physical: [known], slots: [:])
        let acquired = OutputFontHyphenation(physical: [known, new], slots: [new: 45])
        XCTAssertTrue(acquired.preserves(initial))
        XCTAssertFalse(initial.preserves(acquired))
        XCTAssertFalse(OutputFontHyphenation(physical: [known], slots: [known: 45]).preserves(initial))
        XCTAssertFalse(OutputFontHyphenation(physical: [known], slots: [new: 45]).preserves(initial))
        XCTAssertFalse(OutputFontHyphenation(physical: [known, new], slots: [new: -1]).preserves(initial))
        XCTAssertFalse(OutputFontHyphenation(physical: [known, new], slots: [new: -1]).preserves(acquired))
    }

    func testCustomOutputRestoresFloatSkipsButKeepsGlobalInsertionChanges() throws {
        let setup = #"\holdinginserts=0\relax\@fptop=2pt\relax"#
        let body = #"\noindent A\write16{PFX:w:\the\holdinginserts:\number\@fptop}\newpage"#
            + #"\typeout{PFX:t:\the\holdinginserts:\number\@fptop}\noindent B\newpage\noindent C"#
        let read = #"\typeout{PFX:o:\number\outputpenalty:\the\holdinginserts:\number\@fptop}"#
        let routine = read + #"\ifnum\holdinginserts>0 \global\holdinginserts=0 \else\global\holdinginserts=1 \fi"#
            + #"\@fptop=3pt\relax\begingroup\@fptop=4pt\relax\endgroup"# + read + #"\shipout\box255"#
        let doc = try compile(body, routine: routine, setup: setup)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B", "C"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
            "PFX:o:-10000:0:131072", "PFX:o:-10000:1:196608", "PFX:w:1:196608", "PFX:t:1:131072",
            "PFX:o:-10000:1:131072", "PFX:o:-10000:0:196608",
            "PFX:o:-10000:0:131072", "PFX:o:-10000:1:196608"
        ])
        for assignment in [#"\global\@fptop=3pt"#, #"\global\skip43=3pt"#,
                           #"\global\advance\@fptop by1pt"#, #"\globaldefs=1\@fptop=2pt"#] {
            XCTAssertThrowsError(try compile(body, routine: assignment + #"\relax\shipout\box255"#, setup: setup)) {
                XCTAssertTrue(String(describing: $0).contains("Outer layout material"), String(describing: $0))
            }
        }
    }

    func testPrivateSkipMeasurementsSurviveOnlyGlobalOutputAssignments() throws {
        let setup = #"\newskip\Maximum\Maximum=2pt\newskip\Scratch\Scratch=3pt"#
        let routine = #"""
        \typeout{MEASURE:\the\Maximum/\the\Scratch}%
        \Scratch=5pt\global\advance\Maximum by1pt\relax
        \the\SavedOutput
        """#
        let result = try compile(#"A\newpage B"#, routine: routine, setup: setup)
        XCTAssertEqual(result.pages.count, 2)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("MEASURE:") },
                       ["MEASURE:2.0pt/3.0pt", "MEASURE:3.0pt/3.0pt"])
        for command in [#"\newskip\Late\global\Late=4pt"#, #"\newinsert\Note\global\skip\Note=4pt"#,
                        #"\global\count12=255\global\skip189=4pt"#, #"\global\skip\footins=4pt"#,
                        #"\global\parskip=4pt"#] {
            XCTAssertThrowsError(try compile("A", routine: command + #"\relax\the\SavedOutput"#, setup: setup)) {
                XCTAssertTrue(String(describing: $0).contains("Persistent layout changes"), String(describing: $0))
            }
        }
        XCTAssertThrowsError(try compile("A", routine: #"\global\textfloatsep=4pt\relax\the\SavedOutput"#)) {
            XCTAssertTrue(String(describing: $0).contains("Outer layout material"), String(describing: $0))
        }
    }

    func testDirectAndStandardOutputUseThePhysicalBoxForDestinations() throws {
        let body = #"\noindent Ag\label{a} Bg\par\label{b}\noindent Cg"#
        for (routine, x, y) in [
            (#"\shipout\box255"#, Int64(4_736_287), Int64(5_391_647)),
            (#"\shipout\vbox{\kern7pt\moveright5pt\box255}"#, 5_063_967, 5_850_399),
            (#"\@makecol\@outputpage"#, 8_799_519, 8_865_055)
        ] {
            let output = try compile(body, routine: routine)
            let page = try XCTUnwrap(output.pages.first)
            XCTAssertEqual(output.pages.count, 1)
            XCTAssertEqual(page.anchors.map(\.id), ["a", "b"])
            XCTAssertEqual(page.anchors.map(\.xSP), [x + 819_202, x])
            XCTAssertEqual(page.anchors.map(\.ySP), [y, y + 127_431])
        }
    }

    func testCopiedOrDiscardedNativePageDoesNotReserveAPhantomLabel() throws {
        let doc = try compile(#"\noindent A\label{a}\newpage\noindent B\label{a}"#,
            routine: #"\ifnum\count9=0 \setbox0\box255\global\count9=1 \else\shipout\copy255\setbox0\box255\fi"#,
            setup: #"\count9=0"#)
        XCTAssertEqual(doc.pages.count, 1)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "B")
        XCTAssertEqual(page.anchors.map(\.id), ["a"])
        XCTAssertEqual(page.anchors.first?.xSP, 5_200_502)
        XCTAssertEqual(page.anchors.first?.ySP, 5_391_647)
        XCTAssertFalse(doc.messages.contains { $0.contains("multiply defined") })
    }

    func testCustomOutputRetainsOnlyTheSurvivingPartOfASplit() throws {
        let page = try XCTUnwrap(compile(
            #"\noindent Ag\label{first}\par\noindent Bg\label{mid}\par\noindent Cg\label{last}"#,
            routine: #"\setbox0\vsplit255 to12pt\shipout\box255"#).pages.first)
        XCTAssertEqual(page.anchors.map(\.id), ["mid", "last"])
        XCTAssertEqual(page.runs.map(\.text).joined(), "BgCg")
    }

    func testCustomOutputCannotReorderOrDuplicatePhysicalDestinations() throws {
        XCTAssertThrowsError(try compile(#"\noindent A\label{dest}"#,
            routine: #"\shipout\copy255\shipout\box255"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate destination"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\noindent Ag\label{a}\newpage\noindent Bg\label{a}"#,
            routine: #"\ifvoid\held\global\setbox\held\box255\else\shipout\vbox{\box255\box\held}\fi"#,
            setup: #"\newbox\held"#)) {
            XCTAssertTrue(String(describing: $0).contains("Reordering a repeated label"), String(describing: $0))
        }
    }

    func testReaderPlacesCustomOutputDestinationsAtTheRequestedOrigin() throws {
        for percent in [80, 137, 200] {
            for (width, height) in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: width, paperHeightMM: height,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: percent)
                let frame = try ReaderPageFrame(reader)
                let doc = try compile(#"\noindent Ag\label{a} Bg\par\label{b}\noindent Cg"#,
                    routine: #"\shipout\vbox{\kern7pt\moveright5pt\box255}"#, reader: reader)
                let page = try XCTUnwrap(doc.pages.first)
                let x = frame.left + 5 * 65_536
                let y = frame.top + 17 * 65_536
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.anchors.map(\.id), ["a", "b"])
                XCTAssertEqual(page.anchors.map(\.xSP), [frame.physical(x + 819_202), frame.physical(x)])
                XCTAssertEqual(page.anchors.map(\.ySP), [frame.physical(y), frame.physical(y + 127_431)])
            }
        }
    }

    func testAppendedOutputUsesTheSavedProgramAndThenRunsItsTail() throws {
        let doc = try compile(#"\noindent Ag\label{a}\newpage\noindent Bg\label{b}"#,
            routine: #"\the\SavedOutput\typeout{CUSTOM:tail=\thepage}"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["a"], ["b"]])
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.ySP), [8_865_055, 8_865_055])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("CUSTOM:") }, ["CUSTOM:tail=2", "CUSTOM:tail=3"])
    }

    func testSavedOutputCannotConsumeUnrepresentedColumnQueues() throws {
        for routine in [
            #"\def\@deferlist{X}\@makecol\@opcol"#,
            #"\@makecol\@opcol\def\@deferlist{X}\@startcolumn"#,
            #"\@makecol\@opcol\def\@tryfcolumn#1{\gdef\@deferlist{X}}\@startcolumn"#
        ] {
            XCTAssertThrowsError(try compile(#"\noindent Text"#, routine: routine)) {
                let message = String(describing: $0)
                XCTAssertTrue(message.contains("nonempty float queue") ||
                              message.contains("pending float list"), message)
            }
        }
    }

    func testCustomOutputKeepsUnselectedDestinationsAcrossANaturalCut() throws {
        let body = (1...8).map { #"\noindent Ag\label{p\#($0)}\par"# }.joined()
        let doc = try compile(body, routine: #"\the\SavedOutput"#, setup: #"\textheight=28pt"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) },
                       [["p1", "p2"], ["p3", "p4"], ["p5", "p6"], ["p7", "p8"]])
    }

    func testOnlyTheRecoveredLabelOperationMustNotBeCopiedTwice() throws {
        let body = #"\noindent A\label{a}\newpage\noindent B\label{a}"#
        let first = #"\ifnum\count9=0 \setbox0\box255\global\count9=1 \else"#
        for copy in [
            #"\shipout\copy255\shipout\box255"#,
            #"\shipout\vbox{\copy255\box255}"#,
            #"\@makecol\setbox\held\copy\@outputbox\@outputpage\shipout\box\held"#
        ] {
            XCTAssertThrowsError(try compile(body, routine: first + copy + #"\fi"#,
                setup: #"\newbox\held\count9=0"#)) {
                XCTAssertTrue(String(describing: $0).contains("Duplicate physical copy"), String(describing: $0))
            }
        }
        let doc = try compile(body + #"\newpage\noindent C\label{a}"#,
                              routine: first + #"\shipout\box255\fi"#, setup: #"\count9=0"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["a"], []])
        XCTAssertEqual(doc.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testColumnEntryCannotEscapeIntoANestedBoxOrLoseNewQueueState() throws {
        XCTAssertThrowsError(try compile(#"\noindent Ag"#, routine: #"\vbox{\@opcol}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported material in a packed vbox"), String(describing: $0))
        }
        XCTAssertThrowsError(try compile(#"\noindent Ag"#,
            routine: #"\@makecol\@opcol\@startcolumn\gdef\@deferlist{X}"#)) {
            XCTAssertTrue(String(describing: $0).contains("nonempty float queue"), String(describing: $0))
        }
    }

    func testOutputCanReturnTheColumnOrItsContentsAtAForcedBreak() throws {
        for (instruction, y) in [(#"\unvbox255"#, Int64(23_415_868)), (#"\box255"#, 41_440_088)] {
            let doc = try compile(#"\noindent Ag\label{a}\newpage\noindent Bg\label{b}"#,
                routine: #"\ifnum\count9=0 \global\count9=1"# + instruction + #"\else\shipout\box255\fi"#,
                setup: #"\count9=0"#)
            XCTAssertEqual(doc.pages.count, 1)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(page.anchors.map(\.id), ["a", "b"])
            XCTAssertEqual(page.anchors.map(\.ySP), [5_391_647, y])
        }
    }

    func testReturnedLabelMustNotAlreadyBeOnAShippedCopy() throws {
        XCTAssertThrowsError(try compile(#"\noindent Ag\label{a}\newpage\noindent Bg"#,
            routine: #"\ifnum\count9=0 \global\count9=1\shipout\copy255\unvbox255\else\shipout\box255\fi"#,
            setup: #"\count9=0"#)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate destination in a returned output box"),
                          String(describing: $0))
        }
    }

    func testReturnedHeaderPrecedesTheRetainedLabelledLines() throws {
        let body = #"\noindent Ag\label{pa}\par\noindent Bg\label{pb}\par\noindent Cg\label{pc}\par\noindent Dg\label{pd}\par"#
        let doc = try compile(body,
            routine: #"\ifnum\count9=0 \global\count9=1\shipout\box255\hbox{H\label{h}}\else\shipout\box255\fi"#,
            setup: #"\textheight=28pt\count9=0"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["pa", "pb"], ["h", "pc"], ["pd"]])
        XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.ySP),
                       [5_391_647, 6_571_295, 5_391_647, 6_571_295, 5_391_647])
    }

    func testRestoringStandardOutputRetainsTheFirstPhysicalLabelWrite() throws {
        // The first column is lost. B's pending label is returned without
        // an explicit anchor, then C defines the same label before shipout.
        let body = #"\noindent A\label{a}\newpage\noindent B\label{a}\newpage\noindent C\label{a}"#
        let doc = try compile(body,
            routine: #"\ifnum\count9=0 \global\count9=1\setbox0\box255\else\global\output\SavedOutput\unvbox255\fi"#,
            setup: #"\count9=0"#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(page.runs.map(\.text).joined(), "BC")
        XCTAssertEqual(page.anchors.map(\.id), ["a"])
        XCTAssertEqual(page.anchors.first?.xSP, 9_263_734)
        XCTAssertEqual(page.anchors.first?.ySP, 8_865_055)
        XCTAssertEqual(doc.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testNewOccurrenceAfterRecoveryCanBeRepeatedWithoutMovingTheDestination() throws {
        let doc = try compile(#"\noindent A\label{a}\newpage\noindent B\label{a}\newpage\noindent C\label{a}"#,
            routine: #"\ifcase\count9\setbox0\box255\or\shipout\box255\else\shipout\copy255\shipout\box255\fi\global\advance\count9 by 1"#,
            setup: #"\count9=0"#)
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["a"], [], []])
        XCTAssertEqual(doc.messages.filter { $0.contains("multiply defined") }.count, 2)
    }

    func testBuiltinOutputCannotMoveAnEarlierPendingLabelToALaterLine() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\makeatletter
        \newtoks\SavedOutput\SavedOutput=\output
        \count9=0
        \output{\ifnum\count9=0 \global\count9=1\setbox0\box255\else\global\output\SavedOutput\unvbox255\fi}
        \begin{document}
        \noindent A\label{a}\newpage\noindent B\label{a}\newpage\noindent C\label{a}
        \newpage\output\SavedOutput
        \end{document}
        """#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
            maxPasses: 1, fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("requires live single-column output"),
                          String(describing: $0))
        }
    }

    func testHeldOrDiscardedPendingLabelCannotClaimTheNextOrdinaryLabel() throws {
        for action in [#"\setbox0\box255"#, #"\global\setbox\held\box255"#] {
            let doc = try compile(#"\noindent A\label{a}\newpage\noindent B\label{a}\newpage\noindent C\label{a}"#,
                routine: #"\ifnum\count9=0 \global\count9=1\setbox0\box255\else\global\output\SavedOutput"# + action + #"\fi"#,
                setup: #"\newbox\held\count9=0"#)
            let page = try XCTUnwrap(doc.pages.first)
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(page.runs.map(\.text).joined(), "C")
            XCTAssertEqual(page.anchors.map(\.id), ["a"])
            XCTAssertEqual(page.anchors.first?.xSP, 9_272_835)
            XCTAssertEqual(page.anchors.first?.ySP, 8_865_055)
            XCTAssertFalse(doc.messages.contains { $0.contains("multiply defined") })
        }
    }

    func testExplicitPrefixResumesForParagraphWithExistingTopskipAndDepth() throws {
        let doc = try compile(#"\hbox{A}\topskip=30pt\relax\noindent B"#,
            routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.pages.count, 1)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "AB")
        let origin = PageCoordinateOrigin.physicalOneInchSP
        XCTAssertEqual(page.runs.map(\.xSP), [origin, origin])
        XCTAssertEqual(page.runs.map(\.ySP), [origin + 10 * 65_536, origin + 22 * 65_536])
    }

    func testExplicitPrefixKeepsMarkAndDeferredBoxWritesOnEachShippedCopy() throws {
        let doc = try compile(
            #"\hbox{A\write16{PFX:box=\number\count9}}\mark{M}\vskip3pt\noindent B\write16{PFX:text=\number\count9}"#,
            routine: #"\typeout{PFX:mark=\firstmark/\botmark}\count9=3\shipout\copy255\count9=7\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "AB"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
            ["PFX:mark=M/M", "PFX:box=3", "PFX:text=3", "PFX:box=7", "PFX:text=7"])
    }

    func testExplicitPrefixDiscardDoesNotRunAnyDeferredWrites() throws {
        let doc = try compile(
            #"\hbox{A\write16{PFX:box}}\noindent B\write16{PFX:text}\newpage\output\SavedOutput\noindent C"#,
            routine: #"\setbox0\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["C"])
        XCTAssertFalse(doc.messages.contains { $0.hasPrefix("PFX:") })
    }

    func testExplicitPrefixUsesOuterDepthAfterUnboxingBeforeEverypar() throws {
        let doc = try compile(
            #"\setbox2\vbox{\hbox{A}\vskip3pt\hbox{B}}\prevdepth=2pt\unvbox2\noindent C"#,
            routine: #"\shipout\box255"#)
        let page = try XCTUnwrap(doc.pages.first)
        XCTAssertEqual(page.runs.map(\.text).joined(), "ABC")
        // Original latex DVI: copied internal glue for A→B (15pt),
        // then C uses the enclosing 2pt depth, not B's 0pt depth.
        let origin = PageCoordinateOrigin.physicalOneInchSP
        XCTAssertEqual(page.runs.map(\.ySP), [10, 25, 35].map { origin + $0 * 65_536 })
    }

    func testExplicitPrefixFreezesTheFirstPageGoalButNotTheNextOne() throws {
        let doc = try compile(#"\vsize=30pt\hbox{A}\vsize=100pt\hbox{B}\noindent C\par\noindent D"#,
            routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "CD"])
    }

    func testExplicitPrefixExposesAssignedGoalBeforeEverypar() throws {
        let doc = try compile(#"\hbox{A}\pagegoal=71pt\everypar{\typeout{PFX:goal=\the\pagegoal}}\noindent B"#,
            routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, ["PFX:goal=71.0pt"])
    }

    func testExplicitPrefixRejectsRepricingEarlierBreaks() {
        // LaTeX chooses AB / DC for the first case. A replay under the
        // reassigned goal instead chooses A / BDC, silently moving B.
        for body in [
            #"\hbox{A}\hbox{B}\hbox{D}\pagegoal=15pt\noindent C"#,
            #"\hbox{A}\hbox{B}\pagegoal=600pt\noindent C"#,
            #"\hbox{A}\pageshrink=10pt\hbox{B}\noindent C"#
        ] {
            XCTAssertThrowsError(try compile(body, routine: #"\shipout\box255"#), body) { error in
                XCTAssertTrue(String(describing: error).contains("Paragraphs on a pending custom output page"), "\(body): \(error)")
            }
        }
    }

    func testExplicitPrefixBreakHistoryResetsAfterForcedOutput() throws {
        let doc = try compile(#"\hbox{A}\hbox{B}\pagegoal=70pt\penalty-10000\hbox{D}\noindent C"#,
            routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB", "DC"])
    }

    func testExplicitPrefixDoesNotDropUndecidedKernsOrSavedDiscards() {
        for body in [
            #"\hbox{A}\kern1sp\noindent B"#,
            #"\savingvdiscards=1\vskip5pt\hbox{A}\noindent B"#,
            #"\savingvdiscards=1\vskip5pt\hbox{A}\savingvdiscards=0\noindent B"#,
            #"\hbox{A}\write16{PFX:pending}\noindent B"#,
            #"\setbox2=\vbox{\hrule height1pt width3pt\hbox{A}}\unvbox2\noindent B"#
        ] {
            XCTAssertThrowsError(try compile(body, routine: #"\shipout\box255"#), body) { error in
                XCTAssertTrue(String(describing: error).contains("Paragraphs on a pending custom output page"), "\(body): \(error)")
            }
        }
    }

    func testNativeParagraphShipsTheActualOutputBox() throws {
        let doc = try compile(#"\noindent Alpha\par\noindent Beta"#,
            routine: #"\shipout\box255"#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "AlphaBeta")
        XCTAssertEqual(doc.pages[0].runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP)
    }

    func testVerticalSpecialStaysBeforeTopskipAtParagraphEntry() throws {
        let doc = try compile(#"\special{}\noindent A\special{}B"#, routine: #"\shipout\box255"#)
        let page = try XCTUnwrap(doc.pages.first)
        let specials = page.rules.filter { $0.dviEmptySpecial != nil }
        XCTAssertEqual(specials.map(\.ySP), [PageCoordinateOrigin.physicalOneInchSP,
            PageCoordinateOrigin.physicalOneInchSP + 10 * 65_536])
    }

    func testDiscardedNativePageDoesNotShipItsDeferredWrite() throws {
        let doc = try compile(#"\noindent A\write16{NATIVE:discarded}\newpage\output\SavedOutput\noindent B"#,
            routine: #"\setbox0\box255"#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.pages[0].runs.map(\.text).joined(), "B")
        XCTAssertFalse(doc.messages.contains("NATIVE:discarded"))
    }

    func testCopiedNativePageShipsTwiceWithIndependentWrites() throws {
        let doc = try compile(#"\noindent A\write16{NATIVE:write=\number\count9/\number\deadcycles}"#,
            routine: #"\count9=3\shipout\copy255\count9=7\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "A"])
        // The class's initial onecolumn contributes an empty output cycle.
        // Original pdfTeX observes 2 at the first physical shipout, then 0.
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NATIVE:") },
            ["NATIVE:write=3/2", "NATIVE:write=7/0"])
    }

    func testLocalOutputDefinitionsAreVisibleToWritesAndThenRestored() throws {
        let doc = try compile(#"\noindent A\write16{NATIVE:write=\Scope}\newpage\typeout{NATIVE:body=\Scope}"#,
            routine: #"\def\Scope{inside}\shipout\box255"#, setup: #"\def\Scope{outside}"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NATIVE:") },
            ["NATIVE:write=inside", "NATIVE:body=outside"])
    }

    func testCustomOutputCanRestoreTheStandardRoutineGlobally() throws {
        let doc = try compile(#"\noindent A\newpage\noindent B"#,
            routine: #"\global\output\SavedOutput\shipout\box255"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.pages[0].runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP)
        XCTAssertEqual(doc.pages[1].runs.first?.xSP, PageCoordinateOrigin.physicalOneInchSP + 62 * 65_536)
    }

    func testReturnedWritesWaitForTheNextPageAndUseTheRestoredScope() throws {
        let doc = try compile(#"\noindent A\newpage\noindent B"#,
            routine: #"\def\Scope{inside}\shipout\box255\global\output\SavedOutput\write16{NATIVE:return=\Scope}\mark{Returned}\special{}"#,
            setup: #"\def\Scope{outside}"#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NATIVE:") }, ["NATIVE:return=outside"])
        XCTAssertTrue(doc.pages[1].rules.contains { $0.dviEmptySpecial != nil })
    }

    func testCustomOutputPreservesTheOuterPreviousDepth() throws {
        let doc = try compile(#"\noindent Ag\par\dimen8=\prevdepth\typeout{NATIVE:before=\number\dimen8}\newpage\dimen8=\prevdepth\typeout{NATIVE:after=\number\dimen8}"#,
            routine: #"\dimen8=\prevdepth\typeout{NATIVE:inner=\number\dimen8}\shipout\box255"#)
        let before = try XCTUnwrap(doc.messages.first { $0.hasPrefix("NATIVE:before=") })
        let after = try XCTUnwrap(doc.messages.first { $0.hasPrefix("NATIVE:after=") })
        XCTAssertEqual(before.replacingOccurrences(of: "before=", with: "after="), after)
        XCTAssertTrue(doc.messages.contains("NATIVE:inner=-65536000"))
    }

    func testOutputPageCounterPreservesLocalAndGlobalCallerScopes() throws {
        let doc = try compile(#"{\count0=7\noindent A\newpage\typeout{NATIVE:local=\number\count0}}\typeout{NATIVE:outer=\number\count0}\def\CounterAction{\global\count0=9}{\count0=8\noindent B\newpage\typeout{NATIVE:global=\number\count0}}\typeout{NATIVE:outer-global=\number\count0}"#,
            routine: #"\CounterAction\shipout\box255"#, setup: #"\def\CounterAction{\count0=3}"#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NATIVE:") },
            ["NATIVE:local=7", "NATIVE:outer=1", "NATIVE:global=9", "NATIVE:outer-global=9"])
    }

    func testUnconsumedNativeOutputBoxIsDiagnosed() throws {
        XCTAssertThrowsError(try compile(#"\noindent A"#, routine: #"\relax"#)) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }

    func testReturnedNativeOutputBoxWaitsForTheRestoredStandardRoutine() throws {
        let document = try compile(#"\noindent A"#, routine: #"\unvbox255"#)
        XCTAssertEqual(document.pages.count, 1)
        XCTAssertEqual(document.pages[0].runs.map(\.text).joined(), "A")
    }

    func testRepeatedDiscardedNativePagesObeyTheExistingDeadCycleLimit() throws {
        XCTAssertThrowsError(try compile(#"\noindent A\newpage\noindent B\newpage\noindent C"#,
            routine: #"\setbox0\box255"#, setup: #"\maxdeadcycles=2"#)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
        }
    }

    func testNativeDirectOutputUsesReaderMarginsPaperAndPhysicalScale() throws {
        for scale in [80, 137, 200] {
            for paper in [(105.0, 148.0), (148.0, 210.0)] {
                let reader = ReaderPageLayout(paperWidthMM: paper.0, paperHeightMM: paper.1,
                    marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: scale)
                let frame = try ReaderPageFrame(reader)
                let doc = try compile(#"\noindent A"#, routine: #"\shipout\box255"#, reader: reader)
                let page = try XCTUnwrap(doc.pages.first)
                XCTAssertEqual(doc.pages.count, 1)
                XCTAssertEqual(page.widthSP, frame.width)
                XCTAssertEqual(page.heightSP, frame.height)
                XCTAssertEqual(page.runs.first?.xSP, frame.physical(frame.left))
                XCTAssertEqual(page.runs.first?.ySP, frame.physical(frame.top + 10 * 65_536))
                XCTAssertEqual(page.runs.first?.sizeSP, frame.physical(10 * 65_536))
            }
        }
    }

    func testReaderCustomCopiesPreserveAdditionalOffsetsAndRestoreStandardMargins() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        let frame = try ReaderPageFrame(reader)
        let doc = try compile(#"\noindent\pdfsavepos\write16{NATIVE:pos=\the\pdflastxpos/\the\pdflastypos}A\newpage\noindent\pdfsavepos\write16{NATIVE:pos=\the\pdflastxpos/\the\pdflastypos}B"#,
            routine: #"\shipout\copy255{\advance\hoffset by1.25pt\advance\voffset by2.5pt\shipout\box255}\global\output\SavedOutput"#,
            setup: #"\hoffset=7pt\voffset=-3pt"#, reader: reader)
        XCTAssertEqual(doc.pages.count, 3)
        XCTAssertEqual(doc.pages.map { $0.runs.first?.text }, ["A", "A", "B"])
        XCTAssertEqual(doc.pages.map { $0.runs.first?.xSP }, [frame.physical(frame.left),
            frame.physical(frame.left + 81_920), frame.physical(frame.left)])
        XCTAssertEqual(doc.pages.map { $0.runs.first?.ySP }, [frame.physical(frame.top + 655_360),
            frame.physical(frame.top + 819_200), frame.physical(frame.top + 655_360)])
        let positions = try doc.pages.map { page -> String in
            let glyph = try XCTUnwrap(page.runs.first)
            return "NATIVE:pos=\(glyph.xSP)/\(page.heightSP - glyph.ySP)"
        }
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("NATIVE:pos=") }, positions)
    }

    func testReaderCustomMarginsRemainIndependentWhenTheirSumsMatch() throws {
        let first = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        let second = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 10.75, right: 4.125, bottom: 6.25, left: 8.5), textScalePercent: 137)
        let before = try ReaderPageFrame(first), after = try ReaderPageFrame(second)
        XCTAssertEqual(before.measure, after.measure)
        XCTAssertEqual(before.bodyHeight, after.bodyHeight)
        let documents = try [first, second].map {
            try compile(#"\noindent Alpha beta gamma delta"#, routine: #"\shipout\box255"#, reader: $0)
        }
        XCTAssertEqual(documents[0].pages.flatMap(\.runs).map(\.text),
            documents[1].pages.flatMap(\.runs).map(\.text))
        XCTAssertEqual(documents.map { $0.pages.first?.runs.first?.xSP },
            [before.physical(before.left), after.physical(after.left)])
        XCTAssertEqual(documents.map { $0.pages.first?.runs.first?.ySP },
            [before.physical(before.top + 655_360), after.physical(after.top + 655_360)])
    }

    func testReaderCustomOriginIncludesCompactEdgeClearance() throws {
        var reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 0, right: 0, bottom: 0, left: 0), textScalePercent: 137)
        reader.compactHandout = true
        let frame = try ReaderPageFrame(reader)
        let doc = try compile(#"\noindent A"#, routine: #"\shipout\box255"#, reader: reader)
        XCTAssertEqual(doc.pages.first?.runs.first?.xSP, frame.physical(163_840))
        XCTAssertEqual(doc.pages.first?.runs.first?.ySP, frame.physical(819_200))
    }

    func testReaderCustomGlobalMarginChangesRemainExplicit() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        XCTAssertThrowsError(try compile(#"\noindent A"#,
            routine: #"\global\advance\hoffset by1pt\shipout\box255"#, reader: reader)) {
            XCTAssertTrue(String(describing: $0).contains("Changing the page margins inside a document with a fixed reader layout is unsupported"),
                String(describing: $0))
        }
    }

    func testReaderCustomClearpageRetainsItsExplicitOutputBoundary() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 6.25, right: 8.5, bottom: 10.75, left: 4.125), textScalePercent: 137)
        let source = #"\documentclass{probe}\output{\shipout\box255}\begin{document}\noindent A\end{document}"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": source, "probe.cls": initial], maxPasses: 1,
            fontProfile: .computerModern, readerLayout: reader)) {
            XCTAssertTrue(String(describing: $0).contains("Direct shipout with a Reader page override is unsupported"),
                String(describing: $0))
        }
    }
}
