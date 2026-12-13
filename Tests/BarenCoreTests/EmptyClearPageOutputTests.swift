import Foundation
import XCTest
@testable import BarenCore

final class EmptyClearPageOutputTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/empty-clearpage-output")
    }
    private func compile(_ original: String) throws -> PageDocument {
        let source = original.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }
    private func compare(_ name: String, color: Int? = nil) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0)
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let document = try compile(source)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("EMPTY:") }, expected.trace, name)
        XCTAssertEqual(document.pages.count, 1, name)
        XCTAssertEqual(document.pages.flatMap(\.runs).map(\.text).joined(), "X", name)
        if let color {
            XCTAssertEqual(document.pages.flatMap(\.runs).map { $0.fillRGB ?? 0 }, [color], name)
        }
    }

    func testDocumentEndResetsDeadCyclesBeforeCheckingReturnedWrites() throws {
        let doc = try compile(#"""
        \documentclass{article}\begin{document}X\newpage
        \output{\typeout{FINAL=\the\outputpenalty/\the\deadcycles}\setbox0\box255}
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FINAL=") }, ["FINAL=-10001/1"])
    }

    func testSavedOutputReceivesOneFinalNullBoxForAnUnshippedWrite() throws {
        let doc = try compile(#"""
        \documentclass{article}\newtoks\original\original=\output\begin{document}X\newpage
        \hsize=22pt\everyhbox{\typeout{FINAL=everyhbox}}
        \output{\typeout{FINAL=\the\outputpenalty/\the\deadcycles/\number\wd255}\the\original}
        \end{document}
        """#)
        XCTAssertEqual(doc.pages.count, 1)
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("FINAL=") },
                       ["FINAL=-10001/1/0", "FINAL=-1073741824/1/1441792"])
    }

    func testUnconsumedCustomEndOutputFailsExplicitly() throws {
        XCTAssertThrowsError(try compile(#"""
        \documentclass{article}\newtoks\original\original=\output\begin{document}X\newpage
        \output{\ifnum\outputpenalty<-20000 \setbox0\box255\else\the\original\fi}
        \end{document}
        """#)) { error in
            XCTAssertTrue(String(describing: error).contains("Repeated custom output"), "\(error)")
        }
    }

    func testOutputEntryStateAndOuterDepth() throws { try compare("01-state.tex") }
    func testVBoxAndAssignmentHooksRunBeforeOutput() throws { try compare("02-everyvbox-and-assignment.tex") }
    func testLocalStateRestoresAcrossRepeatedOutput() throws { try compare("03-group-and-repetition.tex") }
    func testSavedKernelOutputRunsAsAnOrdinaryProgram() throws { try compare("04-saved-standard-output.tex") }
    func testCurrentClearHelperRunsInsideSavedOutput() throws { try compare("05-current-clear-helper.tex") }
    func testCurrentFloatHelperRunsInItsOriginalGroup() throws { try compare("06-current-float-helper.tex") }
    func testSavedOutputPrimitiveSurvivesRegisterShadowing() throws { try compare("07-token-register-shadow.tex") }
    func testReturnedWriteWaitsForPhysicalOutput() throws { try compare("08-deferred-return.tex") }
    func testLocalOutputAssignmentRestoresAfterGroup() throws { try compare("09-local-output-restoration.tex") }
    func testColumnAndDoublePageCommandsUseTheCallback() throws { try compare("10-column-switch.tex") }
    func testOuterOutputAftergroupTokensAreDiscarded() throws { try compare("16-outer-aftergroup.tex") }

    func testDiscardedPriorWriteNeverRuns() throws { try compare("19-discard-prior-write.tex") }
    func testReturnedPriorWriteWaitsForPhysicalOutput() throws { try compare("20-return-prior-write.tex") }
    func testPriorMarkAndWriteRetainTheirOrder() throws { try compare("21-prior-mark-and-write.tex") }
    func testDiscardedSavedPositionDoesNotUpdateGetters() throws { try compare("22-discard-prior-position.tex") }
    func testReturnedSavedPositionUsesTheFollowingPhysicalPage() throws { try compare("23-return-prior-position.tex") }
    func testDiscardedColorCannotRecolorTheFollowingPage() throws { try compare("24-discard-prior-color.tex", color: 0) }
    func testReturnedColorAppliesAtItsPhysicalPosition() throws { try compare("25-return-prior-color.tex", color: 0xff0000) }
    func testCopiedColorRetainsIndependentStackOccurrences() throws { try compare("26-copy-prior-color.tex", color: 0xff0000) }
    func testOutputRoutineCanReturnAColorNode() throws { try compare("27-created-output-color.tex", color: 0x0000ff) }
    func testColorNodesPreserveVerticalBoxAndTailSemantics() throws { try compare("28-color-node-shape.tex", color: 0) }

    func testChangedWritePrimitiveIsDiagnosed() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("12-replaced-write.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A redefined write inside custom clearpage is unsupported"), String(describing: $0))
        }
    }
    func testPendingColumnHeadingIsDiagnosed() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("13-column-heading-condition.tex"), encoding: .utf8)
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A pending double-column heading in custom clearpage is unsupported"), String(describing: $0))
        }
    }
    func testNativeOutputDoesNotSilentlySkipAChangedClearHelper() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\makeatletter\def\@doclearpage{\relax}\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("A redefined @doclearpage in native clearpage output is unsupported"), String(describing: $0))
        }
    }

    func testOutputEntryCannotInstallAnIgnoredClearHelper() throws {
        let source = #"""
        \documentclass{article}\makeatletter
        \def\replacehelper{\def\@makefcolumn##1{\typeout{EMPTY:EXECUTED}}}
        \begin{document}\afterassignment\replacehelper\clearpage X\end{document}
        """#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("A redefined @makefcolumn in native clearpage output is unsupported"), String(describing: $0))
        }
    }
    func testUnconsumedOutputBoxIsStillRejected() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\output{\relax}\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Output routine did not use all of box 255"), String(describing: $0))
        }
    }
    func testReturnedPageMaterialIsStillRejected() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\output{\unvbox255}\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Page material returned by custom clearpage is unsupported"), String(describing: $0))
        }
    }
    func testEveryVBoxMaterialIsNotSilentlyOmitted() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\output{\setbox0\box255}\everyvbox{\kern1pt}\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Material from everyvbox in custom clearpage is unsupported"), String(describing: $0))
        }
    }
    func testDeadCycleLimitStillBoundsRepeatedEmptyOutput() throws {
        XCTAssertThrowsError(try compile(#"\documentclass{article}\begin{document}\deadcycles=0\maxdeadcycles=2\output{\setbox0\box255}\clearpage\clearpage\clearpage X\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("2 consecutive dead cycles"), String(describing: $0))
        }
    }
}
