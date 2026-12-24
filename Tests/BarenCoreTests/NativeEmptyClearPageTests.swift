import Foundation
import XCTest
@testable import BarenCore

final class NativeEmptyClearPageTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-empty-clearpage")
    }
    private func files(_ original: String, builtin: Bool = false) -> [String: String] {
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#,
            with: builtin ? #"\documentclass{baren}"# : #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}\def\ext@figure{lof}
        \newenvironment{figure}{\@float{figure}}{\end@float}
        \onecolumn\pagestyle{plain}
        """#
        return ["main.tex": source, "probe.cls": initial]
    }
    private func compile(_ original: String, builtin: Bool = false) throws -> PageDocument {
        try Baren.compile(entry: "main.tex", files: files(original, builtin: builtin), fontProfile: .computerModern)
    }
    private func compare(_ name: String, pages: Int = 1, text: String = "X", builtin: Bool = false) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let document = try compile(source, builtin: builtin)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("EMPTY:") }, expected.trace, name)
        XCTAssertEqual(document.pages.count, pages, name)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), text, name)
    }
    func testNativeEmptyTailExecutesLiveHelpersInTheirOriginalGroups() throws { try compare("01-live-helpers.tex") }
    func testClassColumnInitializationCannotInvokeALaterPreambleHelper() throws {
        let doc = try compile(#"""
        \documentclass{article}
        \makeatletter
        \let\oldmakefcolumn\@makefcolumn
        \def\@makefcolumn#1{\typeout{EMPTY:live}\oldmakefcolumn#1}
        \makeatother
        \begin{document}\clearpage X\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0 == "EMPTY:live" }.count, 2)
        XCTAssertEqual(doc.pages.count, 1)
    }
    func testVoidCanBecomeARealEmptyVerticalBox() throws { try compare("02-real-empty-box.tex") }
    func testLocalAndNestedGroupEffectsAcrossRepeatedCallbacks() throws { try compare("03-local-and-repeat.tex") }
    func testAnUnshippedOutputBoxNeverExecutesItsWrite() throws { try compare("04-discarded-box-write.tex") }
    func testAssignmentCallbackChangesTheHelperReadAtInvocation() throws { try compare("05-entry-live-lookup.tex") }
    func testPriorWriteReturnsToTheFollowingPhysicalPage() throws { try compare("06-returned-prior-write.tex") }
    func testActualBodyShipsBeforeTheEmptyTailIsCaptured() throws { try compare("07-after-body.tex", pages: 2, text: "AX") }
    func testSavedRealMaterialAndWritesSurviveCopying() throws { try compare("08-saved-material.tex", text: "ABABX") }
    func testSavedVerticalNodesRemainSplittable() throws { try compare("09-split-saved-material.tex", text: "BAX") }
    func testVBoxHookAndAssignmentCallbackAreResolvedAfterSelection() throws { try compare("10-vbox-live-lookup.tex") }
    func testVBoxHookCanInstallTheFirstLiveHelperOnAnEmptyDocument() throws {
        try compare("11-vbox-first-helper-empty.tex", pages: 0, text: "")
    }
    func testLocalVBoxHooksRunRepeatedlyAndRestoreWithoutAPage() throws {
        try compare("12-local-vbox-hooks-empty.tex", pages: 0, text: "")
    }
    func testInitialVBoxHookFinishesBeforeFollowingBodyOutput() throws { try compare("13-vbox-before-body.tex") }
    func testBuiltinEmptyFlushDoesNotConstructALaTeXColumnBox() throws {
        let source = #"""
        \documentclass{article}\begin{document}
        \everyvbox{\message{BOX}\kern3pt}
        \clearpage\clearpage
        \setbox0=\vbox{\hbox{A}}\setbox1=\hbox{A}
        \dimen0=\ht0\advance\dimen0-\ht1\message{EXTRA=\number\dimen0}
        \end{document}
        """#
        let document = try compile(source, builtin: true)
        XCTAssertEqual(document.messages, ["BOX", "EXTRA=196608"])
        XCTAssertTrue(document.pages.isEmpty)
    }
    func testBuiltinEmptyFlushPreservesHookScopeAndLiveHelpers() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalTry\@tryfcolumn
        {\everyvbox{\message{UNUSED}\def\@tryfcolumn#1{}}
         \clearpage\clearpage}
        \ifx\@tryfcolumn\OriginalTry\message{SAME}\fi
        \setbox0=\vbox{}\end{document}
        """#
        let document = try compile(source, builtin: true)
        XCTAssertEqual(document.messages, ["SAME"])
        XCTAssertTrue(document.pages.isEmpty)
    }
    func testBuiltinHookAfterAnEmptyFlushStillRejectsFollowingBodyOutput() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("13-vbox-before-body.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(source, builtin: true)) {
            XCTAssertTrue(String(describing: $0).contains("Box callbacks with the built-in document class are unsupported"), String(describing: $0))
        }
    }
    func testBuiltinPendingNodesAreNotAnEmptyPage() throws {
        for material in [#"\hbox{}"#, #"\write16{DEFERRED}"#, #"\mark{M}"#] {
            let source = #"\documentclass{article}\begin{document}\everyvbox{\relax}"#
                + material + #"\clearpage\end{document}"#
            XCTAssertThrowsError(try compile(source, builtin: true)) {
                XCTAssertTrue(String(describing: $0).contains("Box callbacks with the built-in document class are unsupported"), String(describing: $0))
            }
        }
    }
    func testBuiltinPhysicalOutputCannotSkipVBoxCallbacks() throws {
        let source = #"\documentclass{article}\begin{document}\everyvbox{\relax}X\newpage\typeout{\thepage}\everyvbox{}\end{document}"#
        XCTAssertThrowsError(try compile(source, builtin: true)) {
            XCTAssertTrue(String(describing: $0).contains("Box callbacks with the built-in document class are unsupported"), String(describing: $0))
        }
    }

    func testVBoxHooksDoNotSilentlyBypassUnsupportedOutput() throws {
        for (name, diagnostic) in [
            ("body-with-vbox-hook.tex", "Box callbacks"),
            ("two-column-vbox-hook.tex", "Box callbacks in a nonempty or two-column native clearpage are unsupported"),
            ("vbox-material.tex", "Material from everyvbox in custom clearpage is unsupported")
        ] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name), encoding: .utf8)
            for builtin in name == "vbox-material.tex" ? [false] : [false, true] {
                let expected = builtin ? "Box callbacks with the built-in document class are unsupported" : diagnostic
                XCTAssertThrowsError(try compile(source, builtin: builtin)) {
                    XCTAssertTrue(String(describing: $0).contains(expected), String(describing: $0))
                }
            }
        }
    }
    func testBuiltinUnusedVBoxMaterialDoesNotCreateAPage() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("negative/vbox-material.tex"), encoding: .utf8)
        let document = try compile(source, builtin: true)
        XCTAssertTrue(document.messages.isEmpty)
        XCTAssertTrue(document.pages.isEmpty)
    }

    func testAnInitialVBoxHookCannotReplacePendingFloatsWithAnEmptyQueue() throws {
        let source = #"\documentclass{article}\begin{document}\begin{figure}[p]\hbox{F}\end{figure}\everyvbox{\relax}\clearpage\end{document}"#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Box callbacks in a nonempty or two-column native clearpage are unsupported"), String(describing: $0))
        }
    }

    func testTwoSidedClearCannotIgnoreTheInitialVBoxHook() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("negative/two-sided-vbox-hook.tex"), encoding: .utf8)
        for builtin in [false, true] {
            XCTAssertThrowsError(try compile(source, builtin: builtin)) {
                XCTAssertTrue(String(describing: $0).contains("Box callbacks in a two-sided native cleardoublepage are unsupported"), String(describing: $0))
            }
        }
    }

    func testClearPageResetsAnAllocatedDimensionBeforeKernelDelegation() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newdimen\heldsize \heldsize=13pt \let\savedoutput\@specialoutput
        \def\@specialoutput{\global\heldsize\z@
          \ifnum\outputpenalty<-\@Mi
            \ifnum\outputpenalty>-\@Miv\global\heldsize=1pt\fi
          \fi\savedoutput}
        \def\check{\typeout{SIZE=\number\heldsize}}
        \begin{document}
        \noindent A\par\newpage\check
        {\heldsize=7pt\clearpage\check}\check
        \heldsize=19pt\twocolumn[\noindent H]\check
        \noindent B\par\end{document}
        """#)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SIZE=") },
                       ["SIZE=851968", "SIZE=0", "SIZE=0", "SIZE=0"])
        XCTAssertEqual(doc.pages.count, 2)
    }

    func testEntryAssignmentSelectsTheLiveSpecialOutputBeforeTheReset() throws {
        let source = #"""
        \documentclass{article}\makeatletter\pagestyle{empty}
        \newdimen\heldsize\heldsize=17pt\let\savedoutput\@specialoutput
        \def\install{\typeout{ENTRY=\number\outputpenalty}%
          \def\@specialoutput{\global\heldsize\z@\savedoutput}}
        \begin{document}
        \afterassignment\install\clearpage\typeout{SIZE=\number\heldsize}
        X\par\heldsize=11pt\clearpage\typeout{SIZE=\number\heldsize}
        Y\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SIZE=") || $0.hasPrefix("ENTRY=") },
                       ["ENTRY=-10001", "SIZE=0", "SIZE=720896"])
        XCTAssertEqual(doc.pages.count, 2)
        let changed = source.replacingOccurrences(of: #"\z@\savedoutput"#, with: #"\z@\relax"#)
        XCTAssertThrowsError(try compile(changed)) {
            XCTAssertTrue(String(describing: $0).contains("redefined @specialoutput"), "\($0)")
        }
    }

    func testClearPageRejectsNonDelegatingOrObservableSpecialBranches() {
        for body in [
            #"\global\heldsize\z@\ifnum\outputpenalty<-\@M\typeout{ACTIVE}\fi\savedoutput"#,
            #"\global\heldsize\z@\ifnum\outputpenalty<-\@Mi\else\typeout{ELSE}\fi\savedoutput"#,
            #"\global\heldsize\z@\ifnum\outputpenalty<-\@Mi\or\fi\savedoutput"#,
            #"\global\heldsize\z@\savedoutput\typeout{END}"#,
            #"\global\heldsize\z@\relax"#,
            #"\global\@colroom\z@\savedoutput"#,
            #"\global\heldsize\p@\savedoutput"#,
            #"\heldsize\z@\savedoutput"#
        ] {
            let source = #"""
            \documentclass{article}\makeatletter
            \newdimen\heldsize\let\savedoutput\@specialoutput
            \def\@specialoutput{\#(body)}
            \begin{document}\clearpage X\end{document}
            """#
            XCTAssertThrowsError(try compile(source), body) {
                XCTAssertTrue(String(describing: $0).contains("redefined @specialoutput"), "\($0)")
            }
        }
    }

    func testChangedSpecialAndClearProgramsRemainExplicitBoundaries() throws {
        for helper in ["@specialoutput", "@doclearpage"] {
            let source = #"\documentclass{article}\begin{document}\makeatletter\let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}\def\"#
                + helper + #"{\relax}\clearpage X\end{document}"#
            XCTAssertThrowsError(try compile(source)) {
                XCTAssertTrue(String(describing: $0).contains("A redefined " + helper + " in native clearpage output is unsupported"), String(describing: $0))
            }
        }
    }

    func testBareTeXClearPageKeepsTheNativePath() throws {
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": #"\clearpage X\clearpage Y"#])
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "XY")
    }

    func testPendingFloatsCannotBeReplacedWithAnEmptyQueue() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \begin{figure}[p]\hbox{F}\end{figure}
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \clearpage\end{document}
        """#
        let doc = try compile(source)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F1"])
    }

    func testFloatSelectionAndPageActionSeeRealRegisters() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OldSelect\@xtryfc
        \def\@xtryfc#1{\typeout{BOX:\number#1/\the\count#1/\ifvbox#1V\else N\fi}\OldSelect#1}
        \let\OldPage\@opcol
        \def\@opcol{\typeout{BOX:page=\thepage}\OldPage}
        \begin{figure}[p]\hbox{F\write16{BOX:write=\thepage}}\end{figure}
        \clearpage
        \let\@opcol\OldPage \let\@xtryfc\OldSelect
        X\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F1", "X2"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BOX:") }, ["BOX:252/56/V", "BOX:page=1", "BOX:write=1"])
    }

    func testAHelperCannotSilentlyDropThePendingRegisterList() {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \begin{figure}[p]\hbox{F}\end{figure}
        \def\@makefcolumn#1{\global\let#1\@empty}
        \clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Deferred floats were not consumed"), String(describing: $0))
        }
    }

    func testLiveColumnWrapperRunsAroundEachOrdinaryOutputPage() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \let\OriginalPage\@opcol
        \def\@opcol{\typeout{WRAP:before=\thepage}\OriginalPage\typeout{WRAP:after=\thepage}}
        \makeatother
        \begin{document}X\newpage Y\end{document}
        """#)
        XCTAssertEqual(doc.pages.count, 2)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WRAP:") },
            ["WRAP:before=1", "WRAP:after=2", "WRAP:before=2", "WRAP:after=3"])
    }

    func testStockFloatReleasesItsRegisterBeforeLaterLiveQueues() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}
        \begin{figure}[p]\hbox{A}\end{figure}\clearpage
        \makeatletter\let\OldSelect\@xtryfc
        \def\@xtryfc#1{\typeout{SLOT:\number#1}\OldSelect#1}\makeatother
        \begin{figure}[t]\hbox{B}\end{figure}\clearpage
        \begin{figure}[t]\hbox{C}\end{figure}\clearpage
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["A1", "B2", "C3"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("SLOT:") }, ["SLOT:251", "SLOT:250"])
    }

    func testOnlyPageWrapperKeepsStockFloatDestinationAndRunsOncePerPage() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}\makeatletter
        \let\O\@opcol\def\@opcol{\typeout{WRAP:\thepage}\O}
        \begin{figure}[p]\hypertarget{x}{F}\end{figure}\clearpage X\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F1", "X2"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [["x"], []])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("WRAP:") }, ["WRAP:1", "WRAP:2"])
    }

    func testStockAndLivePagesCanRecycleMoreThanOneFullRegisterList() throws {
        let body = Array(repeating: ["h", "t", "b", "p"], count: 15).flatMap { $0 }.map {
            #"X\par\begin{figure}["# + $0 + #"]\hbox{A}\end{figure}\clearpage "#
        }.joined()
        for wrapper in ["", #"\let\Old\@makefcolumn\def\@makefcolumn#1{\Old#1}"#] {
            let doc = try compile(#"\documentclass{article}\begin{document}\makeatletter"# + wrapper + " "
                + body + #"""
                \count255=0 \def\@elt#1{\advance\count255 by 1 }\@freelist
                \typeout{FREE:\the\count255}\let\@elt\relax Y\end{document}
                """#)
            XCTAssertEqual(doc.pages.count, 76)
            XCTAssertEqual(doc.pages.flatMap(\.runs).filter { $0.text == "A" }.count, 60)
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FREE:") }, ["FREE:52"])
        }
    }

    func testMixedQueueDoesNotReduceTheFollowingColumnsAllowance() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}\makeatletter
        \let\Old\@makefcolumn\def\@makefcolumn#1{\Old#1}
        \begin{figure}[t]\hbox{A}\end{figure}
        \begin{figure}[b]\hbox{B}\end{figure}
        \begin{figure}[p]\hbox{C}\end{figure}\clearpage
        \begin{figure}[t]\hbox{T}\end{figure}
        \begin{figure}[t]\hbox{U}\end{figure}
        \begin{figure}[b]\hbox{V}\end{figure}X\clearpage Y\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["ABC1", "TUXV2", "Y3"])
    }

    private func floatProject(_ body: String, action: String = "") throws -> CompilationOutput {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalMake\@makefcolumn
        \def\@makefcolumn#1{\OriginalMake{#1}\if@fcolmade \#(action)\fi}
        \makeatother
        \#(body)
        \end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: files(source), fontProfile: .computerModern)
    }

    func testVerticalTargetAndLinkStayOnThePhysicalSheet() throws {
        let output = try floatProject(#"""
        \noindent\hyperlink{x}{See} X\clearpage
        \begin{figure}[p]\hypertarget{x}{F}\end{figure}
        \clearpage Y
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["x"], []])
        XCTAssertEqual(pages[0].runs.filter { $0.link == "#x" }.map(\.text).joined(), "See")
        let dvi = String(decoding: try output.document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(dvi.components(separatedBy: "/DEST pdfmark").count - 1, 1)
        XCTAssertEqual(dvi.components(separatedBy: "/ANN pdfmark").count - 1, 1)
    }

    func testLinkInsideAFloatStillRefersToTheNextPage() throws {
        let output = try floatProject(#"""
        \begin{figure}[p]\noindent\hyperlink{x}{See} F\end{figure}
        \clearpage\noindent A\label{x}
        """#)
        let pages = output.document.pages
        XCTAssertEqual(pages.map { $0.anchors.map(\.id) }, [[], ["x"]])
        XCTAssertEqual(pages[0].runs.filter { $0.link == "#x" }.map(\.text).joined(), "See")
        XCTAssertTrue(pages[0].runs.contains { $0.text == "F" && $0.link == nil })
        XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{x}{{}{2}{}{}{}}\n")
    }

    func testRepackedDeferredDestinationMovesWithTheRealBox() throws {
        let body = #"\begin{figure}[p]\noindent A\label{x} B\end{figure}\clearpage X"#
        let original = try floatProject(body)
        let moved = try floatProject(body, action: #"\setbox\@outputbox\vbox{\kern3pt\box\@outputbox}"#)
        let a = try XCTUnwrap(original.document.pages.first?.anchors.first)
        let b = try XCTUnwrap(moved.document.pages.first?.anchors.first)
        XCTAssertEqual(a.xSP, b.xSP)
        XCTAssertEqual(b.ySP - a.ySP, 3 * 65_536)
        XCTAssertEqual(moved.auxiliary.files["main.aux"], "\\newlabel{x}{{}{1}{}{}{}}\n")
    }

    func testDiscardedDestinationCannotResolveALinkOrReserveTheName() throws {
        let first = #"\begin{figure}[p]\hypertarget{x}{F}\end{figure}\clearpage "#
        let discard = #"\setbox\@outputbox\vbox{\hbox{Z}}"#
        let missing = try floatProject(first + #"\hyperlink{x}{See}"#, action: discard).document
        XCTAssertTrue(missing.pages.flatMap(\.anchors).isEmpty)
        XCTAssertEqual(missing.pages.flatMap(\.runs).filter { $0.unresolvedLink == true }.map(\.text).joined(), "See")
        XCTAssertTrue(missing.messages.contains { $0.contains("1 missing destination(s). First target: x") })
        let replacement = try floatProject(first + #"\hypertarget{x}{M}"#, action: discard)
        XCTAssertEqual(replacement.document.pages.map { $0.anchors.map(\.id) }, [[], ["x"]])
    }

    func testCopyingADeferredDestinationCannotEmitTwoPhysicalTargets() {
        let body = #"\begin{figure}[p]\noindent A\label{x}\end{figure}\clearpage X"#
        let double = #"\setbox\@outputbox\vbox{\copy\@outputbox\box\@outputbox}"#
        XCTAssertThrowsError(try floatProject(body, action: double)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate destination in deferred float output: x"),
                          String(describing: $0))
        }
    }

    func testRepeatedLabelsFollowTheFirstSurvivingFloatInASplitQueue() throws {
        let body = #"""
        \begin{figure}[p]\noindent A\label{x}\par\vskip310pt\end{figure}
        \begin{figure}[p]\noindent B\label{x}\par\vskip246pt\end{figure}
        \clearpage \noindent\hyperlink{x}{See} X
        """#
        for dropped in [1, 2] {
            let output = try floatProject(body,
                action: #"\ifnum\c@page=\#(dropped) \setbox\@outputbox\vbox{\hbox{Z}}\fi"#)
            let expected = dropped == 1 ? 2 : 1
            XCTAssertEqual(output.document.pages.map { $0.anchors.map(\.id) },
                           expected == 2 ? [[], ["x"], []] : [["x"], [], []])
            XCTAssertEqual(output.auxiliary.files["main.aux"], "\\newlabel{x}{{}{\(expected)}{}{}{}}\n")
            XCTAssertFalse(output.document.messages.contains { $0.contains("multiply defined") })
        }
    }

    func testAReinsertedSavedFloatOwnsItsNameBeforeALaterLabel() throws {
        for separation in [" ", #"\clearpage "#] {
            let output = try floatProject(#"""
            \begin{figure}[p]\noindent F\label{x}\end{figure}
            \clearpage \box7\#(separation) A\label{x}
            """#, action: #"\global\setbox7\box\@outputbox\setbox\@outputbox\vbox{\hbox{Z}}"#)
            XCTAssertEqual(output.document.pages.flatMap(\.anchors).map(\.id), ["x"])
            XCTAssertEqual(output.document.pages[1].anchors.map(\.id), ["x"])
            XCTAssertEqual(output.document.messages.filter { $0.contains("multiply defined") }.count, 1)
        }
    }

    func testBodyCannotClaimALaterFloatDestinationBeforeLiveSelection() {
        let body = #"""
        \begin{figure}[p]\noindent F\label{x}\end{figure}
        \noindent B\label{x}\clearpage X
        """#
        for action in ["", #"\setbox\@outputbox\vbox{\hbox{Z}}"#] {
            XCTAssertThrowsError(try floatProject(body, action: action)) {
                XCTAssertTrue(String(describing: $0).contains("preceding its deferred float destination"),
                              String(describing: $0))
            }
        }
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\nofiles\begin{document}\makeatletter
        \let\Orig\@makefcolumn\def\@makefcolumn#1{\Orig{#1}}
        \begin{figure}[p]\noindent F\label{x}\end{figure}
        \noindent B\label{x}\clearpage X\end{document}
        """#)) {
            XCTAssertTrue(String(describing: $0).contains("preceding its deferred float destination"),
                          String(describing: $0))
        }
    }

    func testStockReorderedWritesReportExactlyOneDuplicate() throws {
        for body in [#"\begin{figure}[p]\noindent F\label{x}\end{figure}\noindent B\label{x}"#,
                     #"\noindent B\label{x}\par\begin{figure}[t]\noindent T\label{x}\end{figure}"#] {
            let doc = try compile(#"\documentclass{article}\begin{document}"# + body + #"\clearpage X\end{document}"#)
            XCTAssertEqual(doc.messages.filter { $0.contains("multiply defined") }.count, 1)
            XCTAssertEqual(doc.pages.flatMap(\.anchors).map(\.id), ["x"])
        }
    }

    func testSavedCopyCannotEmitAnAlreadyShippedPhysicalTargetAgain() {
        let body = #"\begin{figure}[p]\noindent F\label{x}\end{figure}\clearpage \box7 X"#
        let action = #"\global\setbox7\copy\@outputbox"#
        XCTAssertThrowsError(try floatProject(body, action: action)) {
            XCTAssertTrue(String(describing: $0).contains("duplicate anchor in a stored box"), String(describing: $0))
        }
    }

    func testNestedLabelRecognizesAReinsertedFloatDestination() throws {
        let output = try floatProject(#"""
        \begin{figure}[p]\noindent F\label{x}\end{figure}
        \clearpage \box7 \vbox{\hbox{A\label{x}}} X
        """#, action: #"\global\setbox7\box\@outputbox\setbox\@outputbox\vbox{\hbox{Z}}"#)
        XCTAssertEqual(output.document.pages.flatMap(\.anchors).map(\.id), ["x"])
        XCTAssertEqual(output.document.messages.filter { $0.contains("multiply defined") }.count, 1)
    }

    func testFloatBoxUsesTheCurrentColumnMeasure() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \columnwidth=410pt
        \begin{figure}[p]\hbox to\columnwidth{A\hfil B}\end{figure}
        \clearpage\end{document}
        """#)
        XCTAssertFalse(doc.messages.contains { $0.contains("Overfull line") })
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["AB1"])
    }

    func testOccupiedFloatRegisterIsNotOverwritten() {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \setbox\bx@A\hbox{user}
        \begin{figure}[p]\hbox{F}\end{figure}
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported float register"), String(describing: $0))
        }
    }

    func testFloatOnlyPagesUseLiveFieldsMarksAndTheirOwnWrites() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\ps@fields{%
          \def\@oddhead{Odd\write16{FL=odd/\thepage}\hfil\botmark}%
          \def\@evenhead{\topmark\hfil Even\write16{FL=even/\thepage}}%
          \def\@oddfoot{\hfil\thepage\hfil}\let\@evenfoot\@oddfoot}
        \pagestyle{fields}
        \begin{document}
        \noindent A\mark{Z}\par
        \begin{figure}[p]\noindent F\label{f}\write16{FL=F/\thepage}\end{figure}
        \noindent B\write16{FL=body/\thepage}
        \clearpage
        \begin{figure}[p]\noindent G\label{g}\write16{FL=G/\thepage}\end{figure}
        \clearpage\noindent W\clearpage
        \typeout{FL=done/\thepage}
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                       ["OddZ", "ZEven", "OddZ", "ZEven"])
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "footer" }.map(\.text).joined() },
                       ["1", "2", "3", "4"])
        XCTAssertEqual(doc.pages.map { $0.anchors.map(\.id) }, [[], ["f"], ["g"], []])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") }, [
            "FL=odd/1", "FL=body/1", "FL=even/2", "FL=F/2", "FL=odd/3", "FL=G/3",
            "FL=even/4", "FL=done/5"
        ])
    }

    func testLiveOutputWrapperSelectsTheHeadOfTheFinalFloatPage() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter\@twosidetrue
        \def\ps@fields{%
          \def\@oddhead{Odd\hfil}\def\@evenhead{Even\hfil}%
          \let\@oddfoot\@empty\let\@evenfoot\@oddfoot}
        \let\stock\@opcol
        \def\@opcol{\typeout{FL=op/\thepage}\def\@evenhead{Final\hfil}\stock}
        \pagestyle{fields}
        \begin{document}\noindent A\par
        \begin{figure}[p]\noindent F\write16{FL=F/\thepage}\end{figure}
        \clearpage\typeout{FL=done/\thepage}
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.filter { $0.role == "header" }.map(\.text).joined() },
                       ["Odd", "Final"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FL=") },
                       ["FL=op/1", "FL=op/2", "FL=F/2", "FL=done/3"])
    }

    func testLiveHeadDoesNotBypassTheRepeatedDestinationGuard() {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\makeatletter
        \def\ps@fields{\def\@oddhead{\thepage\hfil}\let\@oddfoot\@empty}
        \pagestyle{fields}
        \begin{document}
        \begin{figure}[p]\noindent F\label{x}\end{figure}
        \noindent A\label{x}\clearpage B
        \end{document}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("preceding its deferred float destination"),
                          String(describing: error))
        }
    }

    func testFloatOnlyLiveHeadRetainsThePhysicalFieldGuards() throws {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\makeatletter
        \def\ps@fields{\def\@oddhead{\typeout{FL=level/\the\currentgrouplevel}\hfil}\let\@oddfoot\@empty}
        \pagestyle{fields}
        \begin{document}
        \begin{figure}[p]\noindent F\end{figure}
        \clearpage\end{document}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Physical frame group observation"), String(describing: error))
        }
    }

    func testMakeColumnWrapperOnOrdinaryBodyDoesNotRequireAFloatQueue() throws {
        let doc = try compile(#"""
        \documentclass{article}\makeatletter
        \let\Old\@makecol\def\@makecol{\typeout{MAKE:\thepage}\Old}\makeatother
        \begin{document}X\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["X1"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MAKE:") }, ["MAKE:1"])
    }

    func testChangedFloatFractionLeavesLocalPageMinimumScoped() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \renewcommand\floatpagefraction{.35}\@fpmin=17pt
        \begin{figure}[p]\hbox{F}\end{figure}\clearpage
        \typeout{MIN:\number\@fpmin}X\end{document}
        """#)
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["F1", "X2"])
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("MIN:") }, ["MIN:1114112"])
    }

    func testTwoColumnPageCannotBypassAChangedColumnWrapper() {
        let source = #"""
        \documentclass{article}\begin{document}\twocolumn\makeatletter
        \let\OriginalPage\@opcol\def\@opcol{\typeout{WRAP:page}\OriginalPage}
        X\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("An ordinary single-column page is required"), String(describing: $0))
        }
    }

    func testExhaustedFloatRegistersDoNotReuseAPendingBox() {
        let source = #"\documentclass{article}\begin{document}"#
            + String(repeating: #"\begin{figure}[p]\hbox{A}\end{figure}"#, count: 53)
            + #"\end{document}"#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Too many unprocessed floats"), String(describing: $0))
        }
    }

    func testTwoColumnOutputKeepsItsExplicitBoundary() throws {
        let source = #"""
        \documentclass{article}\begin{document}\twocolumn\makeatletter
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A redefined @makefcolumn in native clearpage output is unsupported"), String(describing: $0))
        }
    }
    func testARecursiveEmptyClearPageIsRejected() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \def\@makefcolumn#1{\clearpage}\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported material in a packed vbox: \\baren@clearpage"), String(describing: $0))
        }
    }

    func testInitialEveryVBoxMaterialCannotBeSilentlyDiscarded() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \everyvbox{\kern1pt}\clearpage\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("Material from everyvbox in custom clearpage is unsupported"), String(describing: $0))
        }
    }

    func testRealOutputCyclesRetainTheExistingDeadCycleLimit() throws {
        let source = #"""
        \documentclass{article}\begin{document}\makeatletter
        \let\OriginalMake\@makefcolumn\def\@makefcolumn#1{\OriginalMake#1}
        \deadcycles0\maxdeadcycles2\clearpage\clearpage\clearpage X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
        }
    }
}
