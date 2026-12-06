import Foundation
import XCTest
@testable import BarenCore

final class PDFPageMediaTests: XCTestCase {
    private func compile(_ source: String, reader: ReaderPageLayout? = nil) throws -> PageDocument {
        try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "proof.cls": ""],
                                 readerLayout: reader).document
    }

    func testFormatStockDoesNotMoveTextOrChangeTheClassPaper() throws {
        let input = #"""
        \documentclass{proof}
        \paperwidth=8.5in\paperheight=11in
        \begin{document}Sample\end{document}
        """#
        let page = try XCTUnwrap(compile(input).pages.first)
        XCTAssertEqual(page.widthSP, texDimension("8.5in"))
        XCTAssertEqual(page.heightSP, texDimension("11in"))
        XCTAssertEqual(page.mediaWidthSP, 39_158_276)
        XCTAssertEqual(page.mediaHeightSP, 55_380_990)
        let assigned = input.replacingOccurrences(of: #"\begin{document}"#,
            with: #"\pdfpagewidth=\paperwidth\pdfpageheight=\paperheight\begin{document}"#)
        let sameLayout = try XCTUnwrap(compile(assigned).pages.first)
        XCTAssertNil(sameLayout.mediaWidthSP)
        XCTAssertNil(sameLayout.mediaHeightSP)
        XCTAssertEqual(page.runs.map(\.xSP), sameLayout.runs.map(\.xSP))
        XCTAssertEqual(page.runs.map(\.ySP), sameLayout.runs.map(\.ySP))
    }

    func testShipoutCapturesLocalGlobalAndRestoredDimensionsPerPage() throws {
        let document = try compile(#"""
        \documentclass{proof}
        \begin{document}
        {\pdfpagewidth=220pt \global\pdfpageheight=300pt
          First.\newpage}
        Second.\newpage
        Third.\pdfpagewidth=250pt \end{document}
        """#)
        XCTAssertEqual(document.pages.map(\.mediaWidthSP), [220*65536, 39_158_276, 250*65536])
        XCTAssertEqual(document.pages.map(\.mediaHeightSP), [300*65536,300*65536,300*65536])
    }

    func testFormatPrimitiveValuesAndReaderOverride() throws {
        let source = #"""
        \typeout{FORMAT=\number\pdfpagewidth,\number\pdfpageheight}
        \documentclass{proof}
        \pdfpagewidth=90mm\pdfpageheight=120mm
        \begin{document}Sample.\end{document}
        """#
        let frame = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
            marginsMM: .init(top: 12, right: 8, bottom: 15, left: 17), textScalePercent: 100)
        let result = try compile(source, reader: frame)
        XCTAssertTrue(result.messages.contains("FORMAT=39158276,55380990"))
        XCTAssertNil(result.pages[0].mediaWidthSP)
        XCTAssertNil(result.pages[0].mediaHeightSP)
        XCTAssertEqual(result.pages[0].widthSP, 19_579_138)
    }

    func testDVIOnlyMetadataDoesNotSelectThePhysicalPDFPage() throws {
        let page = try compile(#"""
        \documentclass{proof}
        \paperwidth=8.5in \paperheight=11in
        \AtBeginDvi{\special{papersize=148mm,210mm}}
        \begin{document}X.\end{document}
        """#).pages[0]
        XCTAssertEqual(page.mediaWidthSP, 39_158_276)
        XCTAssertEqual(page.mediaHeightSP, 55_380_990)
        XCTAssertThrowsError(try compile(#"\documentclass{proof}\AtBeginDvi{\special{unknown}}\begin{document}X.\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported first-page DVI special"))
        }
    }

    func testMacroDriverRemainsInDVIExecutionMode() throws {
        let document = try compile(#"""
        \documentclass{proof}
        \def\observed{\typeout{MODE=\the\pdfoutput}}
        \afterassignment\observed\global\pdfoutput=0
        \advance\pdfoutput by 0
        \begin{document}X.\end{document}
        """#)
        XCTAssertTrue(document.messages.contains("MODE=0"))
        XCTAssertThrowsError(try compile(#"\documentclass{proof}\pdfoutput=1\begin{document}X.\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("DVI-mode TeX macro execution"))
        }
    }

    func testLegacyPageIRAndLightweightClassKeepTheirOwnSheet() throws {
        let legacy = Data(#"{"widthSP":123,"heightSP":456,"runs":[],"rules":[],"anchors":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(BarenPage.self, from: legacy)
        XCTAssertNil(decoded.mediaWidthSP)
        let page = try compile(#"\documentclass{baren}\begin{document}X.\end{document}"#).pages[0]
        XCTAssertNil(page.mediaWidthSP)
        XCTAssertNil(page.mediaHeightSP)
        XCTAssertThrowsError(try compile(#"\documentclass{proof}\pdfpagewidth=0pt\begin{document}X.\end{document}"#)) {
            XCTAssertTrue(String(describing: $0).contains("automatic PDF page dimension"))
        }
    }
}
