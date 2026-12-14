import Foundation
import XCTest
@testable import BarenCore

final class ReaderPaperWarningTests: XCTestCase {
    private func run(_ x: Int64, _ y: Int64, role: String = "body",
                     offsets: [Int64]? = nil, turn: QuarterTurn? = nil) -> GlyphRun {
        GlyphRun(text: String(repeating: "X", count: offsets?.count ?? 1), xSP: x, ySP: y,
                 sizeSP: 20, advanceSP: 24, role: role, link: nil, source: nil,
                 glyphOffsetsSP: offsets, quarterTurns: turn)
    }

    private func inspect(_ pages: [BarenPage]) throws -> PageDocument {
        var doc = PageDocument(version: 1, units: "sp", producer: "test", pages: pages,
                               inputs: [], messages: ["kept"])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let before = try encoder.encode(doc.pages)
        try doc.checkReaderPaper()
        let result = try JSONDecoder().decode(PageDocument.self, from: encoder.encode(doc))
        XCTAssertEqual(result.readerPaperWarnings, doc.readerPaperWarnings)
        try doc.checkReaderPaper()
        XCTAssertEqual(result.readerPaperWarnings, doc.readerPaperWarnings)
        XCTAssertEqual(try encoder.encode(doc.pages), before)
        XCTAssertEqual(result.messages, ["kept"])
        return result
    }

    func testInsideOriginsDoNotCreateMetadataOrUseAdvanceAsInk() throws {
        let page = BarenPage(widthSP: 100, heightSP: 150, runs: [run(0, 0), run(99, 149)])
        let doc = try inspect([page, BarenPage(widthSP: 10, heightSP: 10)])
        XCTAssertNil(doc.readerPaperWarnings)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(doc)) as? [String: Any]
        XCTAssertNil(json?["readerPaperWarnings"])
    }

    func testMediaChangesAndCornersReportEachEdgeOnTheRightPage() throws {
        let page = BarenPage(widthSP: 120, heightSP: 100, mediaWidthSP: 90, mediaHeightSP: 110,
                             runs: [run(89, 109), run(90, 110), run(-1, -1, role: "header")])
        let doc = try inspect([BarenPage(widthSP: 300, heightSP: 300), page, page])
        let items = try XCTUnwrap(doc.readerPaperWarnings)
        XCTAssertEqual(items.map(\.page), [2, 2, 2, 2, 3, 3, 3, 3])
        XCTAssertEqual(items.prefix(4).map(\.edge), [.right, .bottom, .top, .left])
        XCTAssertEqual(items.prefix(4).map(\.role), ["body", "body", "header", "header"])
        XCTAssertEqual(items.prefix(4).map(\.runIndex), [1, 1, 2, 2])
        XCTAssertTrue(items.allSatisfy { $0.count == 1 })
    }

    func testDistantOriginsRetainRunAndGlyphIndicesAcrossRotations() throws {
        let page = BarenPage(widthSP: 20, heightSP: 50, runs: [
            run(19, 5, offsets: [0, 1, 4]), run(23, 8), run(23, 9, role: "heading"),
            run(1, 0, offsets: [0, 1, 2], turn: .left),
            run(1, 49, offsets: [0, 1, 3], turn: .right),
            run(1, 34, offsets: [0, 1, 2, 4], turn: .half),
        ])
        let items = try XCTUnwrap(inspect([page]).readerPaperWarnings)
        XCTAssertEqual(items.map(\.count), [3, 1, 2, 2, 2])
        XCTAssertEqual(items.map(\.edge), [.right, .right, .top, .bottom, .left])
        XCTAssertEqual(items.map(\.runIndex), [0, 2, 3, 4, 5])
        XCTAssertEqual(items.map(\.originIndex), [2, 0, 2, 2, 3])
        XCTAssertEqual(items.map(\.xSP), [23, 23, 1, 1, -3])
        XCTAssertEqual(items.map(\.ySP), [5, 9, -2, 52, 34])
    }

    func testVFMovementAndEmptyDelimiterPartArePhysicalOrigins() throws {
        let vf = GlyphRun(text: "山", xSP: 19, ySP: 10, sizeSP: 5, advanceSP: 5, role: "body",
                          link: nil, source: nil, japaneseFont: "jis", inkOffsetSP: 2)
        let part = GlyphRun(text: "", xSP: 0, ySP: -1, sizeSP: 5, advanceSP: 5, role: "math",
                            link: nil, source: nil, texFont: "cmex10", texSlot: 66)
        let items = try XCTUnwrap(inspect([BarenPage(widthSP: 20, heightSP: 50,
                                                     runs: [vf, part])]).readerPaperWarnings)
        XCTAssertEqual(items.map(\.edge), [.right, .top])
        XCTAssertEqual(items.map(\.xSP), [21, 0])
        XCTAssertEqual(items.map(\.ySP), [10, -1])
    }

    func testRunCrossingTheReaderEdgeUsesIndividualOriginsAndOverridesTheStock() throws {
        let source = #"""
        \documentclass{baren}\paperwidth=8.5in\paperheight=11in
        \AtBeginDvi{\special{papersize=8.5in,11in}}
        \begin{document}\noindent\mbox{\hspace*{95mm}XXXX}\par\end{document}
        """#
        for percent in [100, 137] {
            let frame = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                         marginsMM: .init(top: 20.5, right: 9.75, bottom: 24.25, left: 8.125),
                                         textScalePercent: percent)
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                                  readerLayout: frame)
            let encoded = try Baren.json(result.document)
            let doc = try JSONDecoder().decode(PageDocument.self, from: encoded)
            let warning = try XCTUnwrap(doc.readerPaperWarnings?.first { $0.edge == .right && $0.role == "body" })
            let page = doc.pages[warning.page - 1]
            XCTAssertEqual(page.widthSP, 19_579_138)
            XCTAssertNil(page.mediaWidthSP)
            let word = page.runs[warning.runIndex]
            XCTAssertEqual(word.text, "XXXX")
            let offsets = try XCTUnwrap(word.glyphOffsetsSP)
            XCTAssertEqual(warning.xSP, word.xSP + offsets[3])
            XCTAssertEqual(warning.originIndex, 3)
            XCTAssertEqual(warning.count, percent == 100 ? 3 : 4)
        }
    }

    func testReaderCompilerWarnsAtFinalPhysicalPositionOnly() throws {
        let source = #"\documentclass{baren}\begin{document}\noindent\hspace*{-25mm}A\par\end{document}"#
        let files = ["main.tex": source]
        let normal = try Baren.compile(entry: "main.tex", files: files)
        XCTAssertNil(normal.readerPaperWarnings)
        for scale in [80, 100, 137, 200] {
            let frame = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                         marginsMM: .init(top: 20.5, right: 9.75, bottom: 24.25, left: 8.125),
                                         textScalePercent: scale)
            let doc = try Baren.compile(entry: "main.tex", files: files, readerLayout: frame)
            let warnings = try XCTUnwrap(doc.readerPaperWarnings)
            let first = try XCTUnwrap(warnings.first { $0.edge == .left && $0.role == "body" })
            let glyph = doc.pages[first.page - 1].runs[first.runIndex]
            XCTAssertEqual(glyph.text, "A")
            XCTAssertEqual(first.xSP, glyph.xSP)
            XCTAssertEqual(first.ySP, glyph.ySP)
            XCTAssertLessThan(first.xSP, 0)
            XCTAssertEqual(first.count, 1)
            XCTAssertEqual(doc.messages, normal.messages)
        }
    }
}
