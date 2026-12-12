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
    private func compile(_ original: String, builtin: Bool = false) throws -> PageDocument {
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
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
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
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A redefined @makefcolumn in native clearpage output is unsupported"), String(describing: $0))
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
