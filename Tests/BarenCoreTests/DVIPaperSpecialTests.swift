import XCTest
@testable import BarenCore

final class DVIPaperSpecialTests: XCTestCase {
    private func compile(_ source: String, profile: BarenEngineProfile = .dvi,
                         reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": ""],
                                 fontProfile: .computerModern, engineProfile: profile, readerLayout: reader).document
    }

    func testLastShippedSpecialSelectsAllDVISheetsWithoutReflow() throws {
        let source = #"""
        \documentclass{proof}\special{papersize=174mm,247mm}
        \begin{document}A\newpage B\special{papersize=90mm,120mm}\end{document}
        """#
        let result = try compile(source)
        XCTAssertEqual(result.pages.count, 2)
        XCTAssertEqual(result.pages.map(\.mediaWidthSP), [texDimension("90mm"), texDimension("90mm")])
        XCTAssertEqual(result.pages.map(\.mediaHeightSP), [texDimension("120mm"), texDimension("120mm")])
        XCTAssertEqual(result.pages.map(\.widthSP), [texDimension("8.5in"), texDimension("8.5in")])
        XCTAssertTrue(result.pages.allSatisfy { $0.rules.isEmpty })
        let plain = try compile(source.replacingOccurrences(of: #"\special{papersize=174mm,247mm}"#, with: "")
                                     .replacingOccurrences(of: #"\special{papersize=90mm,120mm}"#, with: ""))
        XCTAssertEqual(result.pages.flatMap(\.runs).map(\.xSP), plain.pages.flatMap(\.runs).map(\.xSP))
        XCTAssertEqual(result.pages.flatMap(\.runs).map(\.ySP), plain.pages.flatMap(\.runs).map(\.ySP))
    }

    func testDiscardedBoxDoesNotSelectPaperButCopiesKeepCapturedDimensions() throws {
        let preamble = #"""
        \documentclass{proof}\newdimen\chosen\chosen=90mm
        \setbox0=\hbox{\special{papersize=\the\chosen,120mm}}\chosen=174mm
        \begin{document}A
        """#
        let discarded = try compile(preamble + #"\end{document}"#)
        XCTAssertNil(discarded.pages[0].mediaWidthSP)
        let copied = try compile(preamble + #"\copy0\newpage B\copy0\end{document}"#)
        XCTAssertEqual(copied.pages.map(\.mediaWidthSP), [texDimension("90mm"), texDimension("90mm")])
        XCTAssertTrue(copied.pages.allSatisfy { $0.rules.isEmpty })
    }

    func testGroupRestorationDoesNotUndoShippedSpecialAndEmptyJobDoesNotShipIt() throws {
        let result = try compile(#"\documentclass{proof}{\special{papersize=174mm,247mm}}\begin{document}A\end{document}"#)
        XCTAssertEqual(result.pages[0].mediaWidthSP, texDimension("174mm"))
        let empty = try compile(#"\documentclass{proof}\setbox0=\hbox{\special{papersize=174mm,247mm}}\begin{document}\end{document}"#)
        XCTAssertTrue(empty.pages.isEmpty)
    }

    func testPDFModeUsesDriverRegistersRatherThanDVIPaperSpecials() throws {
        let source = #"""
        \documentclass{proof}\special{papersize=174mm,247mm}
        \pdfpagewidth=148mm\pdfpageheight=210mm
        \begin{document}A\special{papersize=90mm,120mm}\end{document}
        """#
        let page = try compile(source, profile: .standard).pages[0]
        XCTAssertEqual(page.mediaWidthSP, texDimension("148mm"))
        XCTAssertEqual(page.mediaHeightSP, texDimension("210mm"))
        XCTAssertTrue(page.rules.isEmpty)
    }

    func testFirstPageHookPrecedesDirectShippedDeclarations() throws {
        let preamble = #"\documentclass{proof}\AtBeginDvi{\special{papersize=174mm,247mm}}"#
        let hook = try compile(preamble + #"\begin{document}A\newpage B\end{document}"#)
        XCTAssertEqual(hook.pages.map(\.mediaWidthSP), [texDimension("174mm"), texDimension("174mm")])
        let direct = try compile(preamble + #"\begin{document}A\newpage B\special{papersize=90mm,120mm}\end{document}"#)
        XCTAssertEqual(direct.pages.map(\.mediaWidthSP), [texDimension("90mm"), texDimension("90mm")])
    }

    func testIndependentDVIStockUsesLastDeclarationAndFirstPageHeadersOnlyOnce() throws {
        let source = #"""
        \documentclass{proof}
        \AtBeginDvi{\special{papersize=105mm,148mm}}
        \AtBeginDvi{\special{papersize=174mm,247mm}}
        \AddToHook{shipout/firstpage}{\special{header=l3backend-dvips.pro}}
        \AddToHookNext{shipout/firstpage}{\special{header=l3backend-dvips.pro}}
        \begin{document}A\newpage
        \AddToHook{shipout/firstpage}{\unsupportedLateRegistration}
        B\newpage C\end{document}
        """#
        let document = try compile(source)
        XCTAssertEqual(document.pages.count, 3)
        XCTAssertEqual(document.dviHeaderFiles, ["l3backend-dvips.pro", "l3backend-dvips.pro"])
        XCTAssertEqual(document.pages.map(\.mediaWidthSP), Array(repeating: texDimension("174mm"), count: 3))
        XCTAssertEqual(document.pages.map(\.mediaHeightSP), Array(repeating: texDimension("247mm"), count: 3))
    }

    func testLateFirstPageMaterialIsRejectedEvenWithoutAnyHeader() throws {
        let source = #"\documentclass{proof}\begin{document}A\newpage\AtBeginDvi{\relax}B\end{document}"#
        XCTAssertThrowsError(try compile(source)) {
            XCTAssertTrue(String(describing: $0).contains("AtBeginDvi after first page shipout"), "\($0)")
        }
    }

    func testExplicitCopiesObserveOnlyTheFirstPhysicalHook() throws {
        func output(_ hook: String, inspectPacking: Bool = false) throws -> PageDocument {
            let observation = inspectPacking ? #"\immediate\write16{RESULT:\the\badness}"# : ""
            let source = #"\documentclass{proof}\AddToHook{shipout/firstpage}{"# + hook
                + #"}\begin{document}\vsize=40pt\output{\shipout\copy255"# + observation
                + #"\shipout\box255}\hbox{A}\penalty-10000\end{document}"#
            return try compile(source)
        }
        let empty = try output(#"\relax"#)
        XCTAssertNil(empty.dviHeaderFiles)
        XCTAssertEqual(empty.pages.prefix(2).map { $0.runs.map(\.text).joined() }, ["A", "A"])
        XCTAssertThrowsError(try output(#"\relax"#, inspectPacking: true)) {
            XCTAssertTrue(String(describing: $0).contains("uninitialized backend first-page packing"))
        }
        let declared = try output(#"\special{header=l3backend-dvips.pro}"#, inspectPacking: true)
        XCTAssertEqual(declared.dviHeaderFiles, ["l3backend-dvips.pro"])
        XCTAssertTrue(declared.messages.contains("RESULT:10000"))
        XCTAssertThrowsError(try output(#"\shipout\hbox{bad}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported shipout/firstpage hook at first physical shipout"))
        }
    }

    func testWrongFirstDeclarationCannotBeHiddenByAMatchingSecondOneInReader() {
        let source = #"""
        \documentclass{baren}\paperwidth=8.5in\paperheight=11in
        \AtBeginDvi{\special{papersize=7in,11in}}
        \AtBeginDvi{\special{papersize=8.5in,11in}}
        \begin{document}A\end{document}
        """#
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12), textScalePercent: 137)
        XCTAssertThrowsError(try compile(source, profile: .standard, reader: reader)) {
            XCTAssertTrue(String(describing: $0).contains("DVI papersize differs"))
        }
    }

    func testPaperWhatsitSurvivesMathTextBoxesAndDoesNotDisturbColorOrder() throws {
        let result = try compile(#"""
        \documentclass{proof}\begin{document}
        \special{color push rgb 1 0 0}A
        $\hbox{\special{papersize=174mm,247mm}B}$
        \special{color pop}C\end{document}
        """#)
        XCTAssertEqual(result.pages[0].mediaWidthSP, texDimension("174mm"))
        XCTAssertEqual(result.pages[0].runs.map(\.fillRGB), [0xff0000, 0xff0000, nil])
        XCTAssertTrue(result.pages[0].rules.isEmpty)
        XCTAssertTrue(result.pages[0].paintOrder?.allSatisfy { $0.kind == "run" } == true)
    }

    func testReaderPaperOverridesBothDVIAndPDFDeclarations() throws {
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12), textScalePercent: 137)
        let source = #"\documentclass{proof}\special{papersize=174mm,247mm}\pdfpagewidth=90mm\pdfpageheight=120mm\begin{document}A\end{document}"#
        for profile in [BarenEngineProfile.dvi, .standard] {
            let page = try compile(source, profile: profile, reader: reader).pages[0]
            XCTAssertEqual(page.widthSP, 19_579_138)
            XCTAssertEqual(page.heightSP, 27_597_261)
            XCTAssertNil(page.mediaWidthSP)
            XCTAssertNil(page.mediaHeightSP)
        }
    }

    func testMalformedDimensionsAndUnsupportedUnitsRemainDiagnosed() {
        for dimensions in ["1pt", "1pt,2pt,3pt", "0pt,10pt", "-1pt,10pt", "4001pt,10pt",
                           "1em,10pt", "1pt junk,10pt", "1.2.3pt,10pt", "NaNpt,10pt"] {
            XCTAssertThrowsError(try compile(#"\documentclass{proof}\special{papersize="# + dimensions
                + #"}\begin{document}A\end{document}"#))
        }
    }
}
