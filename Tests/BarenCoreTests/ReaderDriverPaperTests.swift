import XCTest
@testable import BarenCore

final class ReaderDriverPaperTests: XCTestCase {
    private let layout = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
        marginsMM: .init(top: 15, right: 12, bottom: 15, left: 12), textScalePercent: 150)

    private func compile(_ declaration: String) throws -> PageDocument {
        let source = #"""
        \documentclass{baren}\paperwidth=8.5in\paperheight=11in
        \AtBeginDvi{\special{papersize=\#(declaration)}}
        \begin{document}X\end{document}
        """#
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex":source], readerLayout: layout).document
    }

    func testLiteralClassStockAndDynamicStockUseTheSameReaderPaper() throws {
        let literal = try compile("8.5in,11in")
        let dynamic = try compile(#"\the\paperwidth,\the\paperheight"#)
        XCTAssertEqual(try Baren.json(literal), try Baren.json(dynamic))
        XCTAssertEqual(literal.pages[0].widthSP, 19_579_138)
        XCTAssertEqual(literal.pages[0].heightSP, 27_597_261)
    }

    func testUnknownAndMixedSheetStillRejectedWithReaderOverride() {
        for declaration in ["7in,11in", #"8.5in,\the\paperheight"#] {
            XCTAssertThrowsError(try compile(declaration)) {
                XCTAssertTrue(String(describing: $0).contains("DVI papersize differs"))
            }
        }
    }
}
