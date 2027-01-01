import XCTest
@testable import BarenCore

final class PreviousParagraphLinesTests: XCTestCase {
    private func messages(_ body: String, engine: BarenEngineProfile = .dvi) throws -> [String] {
        let source = #"""
        \documentclass{probe}
        \begin{document}
        \hsize=120pt\parindent=0pt\relax
        \def\observe{\edef\result{\number\prevgraf}\immediate\write16{PG=\result}}
        \def\markrule{\vrule width170011sp height81019sp depth17011sp\relax}
        \#(body)
        \end{document}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                 fontProfile: .computerModern, engineProfile: engine).messages
    }

    func testNearestVerticalListIsSharedWithHorizontalBoxesAndOrdinaryGroups() throws {
        let body = #"""
        \prevgraf=3\relax
        \setbox0=\hbox{\observe{\prevgraf=5\relax}\observe}
        \observe
        \setbox0=\vbox{\observe\prevgraf=7\relax
          \setbox2=\hbox{\afterassignment\observe\global\prevgraf=8\relax}
          \setbox2=\vtop{\observe\global\prevgraf=9\relax\observe}
          \observe}
        \observe
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertEqual(try messages(body, engine: engine),
                           ["PG=3", "PG=5", "PG=5", "PG=0", "PG=8", "PG=0", "PG=9", "PG=8", "PG=5"])
        }
    }

    func testParagraphEntryResetsTheCounterBeforeEveryPar() throws {
        let body = #"""
        \setbox0=\vbox{\prevgraf=3\relax
          \everypar{\observe\prevgraf=7\relax}
          \noindent\markrule\observe\par\observe
          \noindent\markrule\hfil\penalty-10000\markrule\par\observe}
        """#
        XCTAssertEqual(try messages(body), ["PG=0", "PG=7", "PG=8", "PG=0", "PG=9"])
    }

    func testAdjustmentAndAlignmentHaveIndependentCounters() throws {
        let body = #"""
        \setbox0=\vbox{\noindent\prevgraf=5\relax
          A\vadjust{\observe\global\prevgraf=9\relax\observe}\observe\par\observe
          \halign{#&#\cr
            \observe A\prevgraf=7\relax&\observe B\cr
            \noalign{\observe\global\prevgraf=8\relax}
            C\observe&D\cr}\observe}
        """#
        XCTAssertEqual(try messages(body), ["PG=0", "PG=9", "PG=5", "PG=6", "PG=0", "PG=7", "PG=7", "PG=8", "PG=6"])
    }

    func testLineOffsetSelectsTheMeasureEvenWhenSetAfterTheFirstBreak() throws {
        let body = #"""
        \setbox0=\vbox{\parshape=2 0sp 600011sp 100003sp 920019sp\relax
          \noindent\markrule\hfil\penalty-10000\prevgraf=7\relax\markrule\par
          \observe\setbox2=\lastbox\unskip\unpenalty\setbox4=\lastbox
          \message{widths=\number\wd4,\number\wd2}}
        \message{outer=\number\wd0}
        """#
        XCTAssertEqual(try messages(body), ["PG=9", "widths=920019,920019", "outer=0"])
    }

    func testDisplayedMathAndResumedParagraphUseTheSameCounter() throws {
        let body = #"""
        \abovedisplayskip=1pt\belowdisplayskip=1pt
        \setbox0=\vbox{\noindent\markrule\prevgraf=7\relax
          $$\observe\global\prevgraf=4\relax\hbox{\markrule}$$\observe\markrule\par\observe}
        """#
        XCTAssertEqual(try messages(body), ["PG=8", "PG=7", "PG=8"])
    }

    func testMathShiftStartsTheParagraphBeforeItsFirstAssignment() throws {
        let body = #"""
        $\prevgraf=7\relax x$\par\observe
        \setbox0=\vbox{$\prevgraf=7\relax x$\par\observe}
        $\hbox{\observe\prevgraf=4\relax X}\observe$\par\observe
        \everymath{\prevgraf=7\relax}\setbox0=\vbox{$x$\par\observe}
        """#
        XCTAssertEqual(try messages(body), ["PG=8", "PG=8", "PG=0", "PG=4", "PG=5", "PG=8"])
    }

    func testNestedArraysShareCountsAcrossCellsWithoutChangingTheParagraph() throws {
        let body = #"""
        \noindent A\prevgraf=5\relax
        $\begin{array}{cc}\observe\prevgraf=7\relax x&
          \observe\begin{array}{c}\observe\global\prevgraf=8\relax y\end{array}\observe\\
          \observe z&x\end{array}\observe$\par\observe
        """#
        XCTAssertEqual(try messages(body), ["PG=0", "PG=7", "PG=0", "PG=7", "PG=7", "PG=5", "PG=6"])
    }

    func testTablesHaveTheirOwnCountAndDeferToNestedVerticalBoxes() throws {
        let body = #"""
        \noindent A\prevgraf=5\relax
        \begin{tabular}{cc}\observe\prevgraf=7\relax X&
          \observe\vbox{\observe\global\prevgraf=8\relax\observe}\observe\\
          \observe Z&X\end{tabular}\observe\par\observe
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertEqual(try messages(body, engine: engine),
                           ["PG=0", "PG=7", "PG=0", "PG=8", "PG=7", "PG=7", "PG=5", "PG=6"])
        }
    }

    func testReadsWithoutAssignmentsInAnAlignmentAndAfterADisplay() throws {
        let body = #"""
        \setbox0=\vbox{X\par\observe\halign{#\cr \observe X\cr}\observe}
        \abovedisplayskip=1pt\belowdisplayskip=1pt
        \setbox0=\vbox{\noindent X$$x$$\observe\par\observe}
        """#
        XCTAssertEqual(try messages(body), ["PG=1", "PG=0", "PG=1", "PG=4", "PG=4"])
    }

    func testPendingVerticalMaterialDoesNotSuppressTheAssignment() throws {
        let body = #"""
        \vskip 1pt\prevgraf=5\relax\observe
        \setbox0=\vbox{\vskip2pt}\unvbox0\prevgraf=6\relax\observe
        X\par\observe
        """#
        XCTAssertEqual(try messages(body), ["PG=5", "PG=6", "PG=1"])
    }

    func testInlineBoxDimensionsDoNotFlushAnEmptyLineBeforeTheFormula() throws {
        func position(_ change: String, indent: Int) throws -> Int64 {
            let source = #"""
            \documentclass{probe}\begin{document}
            \hsize=120pt\parindent=\#(indent)pt\relax
            $\vcenter{\#(change)\relax\hbox{A}}$\par
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                        fontProfile: .computerModern, engineProfile: .dvi)
            XCTAssertEqual(doc.pages.count, 1)
            return try XCTUnwrap(doc.pages.first?.runs.first).ySP
        }
        for indent in [0, 15] {
            let reference = try position("", indent: indent)
            for change in [#"\textheight=150pt"#, #"\paperheight=150pt"#, #"\footskip=12pt"#] {
                XCTAssertEqual(try position(change, indent: indent), reference, change)
            }
        }
    }

    func testMathAtTheStartOfAVerticalBoxInsideATableResetsOnlyTheChildCount() throws {
        let body = #"""
        \noindent\prevgraf=4\relax\begin{tabular}{c}
        \prevgraf=5\relax\vbox{$\prevgraf=7\relax x$\observe}\observe
        \end{tabular}\observe\par\observe
        """#
        for engine in [BarenEngineProfile.dvi, .pdfTeX, .standard] {
            let values = try messages(body, engine: engine).filter { $0.hasPrefix("PG=") }
            XCTAssertEqual(values, ["PG=7", "PG=5", "PG=4", "PG=5"])
        }
    }

    func testInlineCounterSurvivesBoxOperandsAtParagraphStart() throws {
        let body = #"""
        Y\par\observe
        $\hbox{\observe $\prevgraf=7\relax x$\observe}\observe$\par\observe
        $\prevgraf=7\relax\vcenter{\textheight=150pt\relax\hbox{A}}\observe$\par\observe
        """#
        XCTAssertEqual(try messages(body), ["PG=1", "PG=0", "PG=7", "PG=7", "PG=8", "PG=7", "PG=8"])
    }

    func testMaximumIntegerCanBeReadAndResetWithoutAdvancingTheCounter() throws {
        let body = #"""
        \let\lines\prevgraf
        \noindent X\lines=2147483647\relax\observe\lines=0\relax\par\observe
        """#
        XCTAssertEqual(try messages(body), ["PG=2147483647", "PG=1"])
    }

    func testLargestRepresentableResultCountsLinesInsteadOfWords() throws {
        let body = #"\noindent A B C\prevgraf=2147483646\relax\par\observe"#
        XCTAssertEqual(try messages(body), ["PG=2147483647"])
        XCTAssertThrowsError(try messages(#"\noindent A\hfil\penalty-10000 B\prevgraf=2147483646\relax\par"#))
    }

    func testInlineMathDoesNotAddDisplayLines() throws {
        let body = #"\noindent A\prevgraf=2147483643\relax$X$\observe\par\observe"#
        XCTAssertEqual(try messages(body), ["PG=2147483643", "PG=2147483644"])
    }

    func testDisplayAlignmentPreservesOnlyAssignmentsMadeAfterTheShift() throws {
        // The built-in class leaves the display skips unset. Its
        // implicit paragraph is laid out only once the alignment starts.
        func counts(_ body: String) throws -> [String] {
            let source = #"""
            \documentclass{baren}\begin{document}
            \prevgraf=9\relax
            \#(body)
            \edef\result{\number\prevgraf}\immediate\write16{PG=\result}
            \end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                     fontProfile: .computerModern, engineProfile: .dvi).messages
        }
        XCTAssertEqual(try counts(#"$$\halign{#\cr X\cr}$$"#), ["PG=4"])
        XCTAssertEqual(try counts(#"$$\prevgraf=7\relax\halign{#\cr X\cr}$$"#), ["PG=10"])
        XCTAssertEqual(try counts(#"$$\prevgraf=0\relax\halign{#\cr X\cr}$$"#), ["PG=3"])
        XCTAssertEqual(try counts(#"$$\prevgraf=2147483644\relax\halign{#\cr X\cr}$$"#), ["PG=2147483647"])
        XCTAssertThrowsError(try counts(#"$$\prevgraf=2147483645\relax\halign{#\cr X\cr}$$"#))
    }

    func testCompactDisplayResetsVerticalCountsAndKeepsTheResumedLineMeasure() throws {
        func sample(_ prefix: String, _ inside: String = "", after: Int = 5,
                    preceding: String = "") throws -> PageDocument {
            let source = #"""
            \documentclass{baren}\begin{document}
            \hsize=120pt\parindent=0pt\relax \#(preceding)
            \hangindent=30pt\hangafter=\#(after)\relax
            \def\observe{\edef\result{\number\prevgraf}\immediate\write16{PG=\result}}
            \#(prefix)$$\#(inside)x$$\observe Text\par\observe
            \end{document}
            """#
            return try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                     fontProfile: .computerModern, engineProfile: .dvi)
        }
        func position(_ document: PageDocument) throws -> Int64 {
            try XCTUnwrap(document.pages.first?.runs.first { $0.text == "T" }).xSP
        }
        let reference = try sample("")
        XCTAssertEqual(reference.messages, ["PG=4", "PG=5"])
        let start = try position(reference)
        for value in [0, 9, 2_147_483_647] {
            let doc = try sample("\\prevgraf=\(value)\\relax")
            XCTAssertEqual(doc.messages, reference.messages)
            XCTAssertEqual(try position(doc), start)
        }
        let early = try sample("", after: 1)
        XCTAssertEqual(try position(early), start)
        for prefix in [#"\prevgraf=0\relax"#, #"\prevgraf=9\relax"#] {
            let reset = try sample(prefix, after: 1)
            XCTAssertEqual(try position(reset), start)
            XCTAssertEqual(reset.messages, early.messages)
        }
        let initial = try sample("", after: 1, preceding: #"A\par"#)
        let finished = try sample("", after: 1, preceding: #"A\prevgraf=7\relax\par"#)
        XCTAssertEqual(try position(finished), try position(initial))
        XCTAssertEqual(finished.messages, initial.messages)
        let assigned = try sample("", #"\prevgraf=7\relax "#)
        XCTAssertEqual(assigned.messages, ["PG=10", "PG=11"])
        XCTAssertEqual(try position(assigned), start + 30 * 65_536)
        XCTAssertThrowsError(try sample("", #"\prevgraf=2147483645\relax "#))
    }

    func testOutputActionsCannotReadOrOverwriteAnOpenTablesCount() {
        let job = EngineJob(project: .memory([:]))
        job.pendingLineCounts.append((0, 7))
        let outer = job.enterOutputAction(page: 1, marks: TeXMarkSnapshot())
        XCTAssertNil(job.pendingLineCountIndex)
        job.pendingLineCounts.append((0, 3))
        let inner = job.enterOutputAction(page: 2, marks: TeXMarkSnapshot())
        XCTAssertNil(job.pendingLineCountIndex)
        job.discardOutputAction(inner)
        XCTAssertEqual(job.pendingLineCounts.last?.lines, 3)
        job.discardOutputAction(outer)
        XCTAssertEqual(job.pendingLineCounts.count, 1)
        XCTAssertEqual(job.pendingLineCounts.last?.lines, 7)
    }

    func testDisplayAddsThreeLinesWithoutWrapping() throws {
        let body = #"\noindent A\prevgraf=2147483643\relax$$X$$\observe\par\observe"#
        XCTAssertEqual(try messages(body), ["PG=2147483647", "PG=2147483647"])
        XCTAssertThrowsError(try messages(#"\noindent A\prevgraf=2147483646\relax$$X$$\par"#))
        XCTAssertThrowsError(try messages(#"\noindent X$$\prevgraf=2147483645\relax X$$\par"#))
    }

    func testInvalidCountsAndPrefixesAreRejected() {
        for entry in [#"\prevgraf=-1"#, #"\prevgraf=2147483648"#, #"\long\prevgraf=2"#, #"\outer\prevgraf=2"#] {
            XCTAssertThrowsError(try messages(#"\setbox0=\vbox{"# + entry + "}"), entry)
        }
        XCTAssertThrowsError(try messages(#"\noindent X\prevgraf=2147483647\relax\par"#))
    }
}
