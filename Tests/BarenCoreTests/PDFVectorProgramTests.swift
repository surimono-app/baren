import XCTest
@testable import BarenCore

final class PDFVectorProgramTests: XCTestCase {
    private typealias Fixture = VectorPDFFixture
    private let point = SourcePoint(file: "figure.pdf", line: 1, column: 1)

    private func read(_ text: String, remaining: Int = 512) throws -> [PDFDrawing] {
        let page = try PDFVectorPage(Fixture.page(text))
        var program = PDFVectorProgram(page: page, at: point, remaining: remaining)
        return try program.read()
    }

    func testExternalPathUsesLiteralOperatorsAndClipsToThePage() throws {
        let text = "q 1 J 2 j 12 M [1 2] 0 d 0.7 w 1 0 0 RG 1 2 m 2 3 l 3 4 5 6 7 8 c h B* Q"
        let ops = try read(text)
        XCTAssertEqual(Array(ops.prefix(4)), [.save, .geometry(.rectangle([60, 24, 0, 0])),
                                              .clip(evenOdd: false), .geometry(.newPath)])
        XCTAssertEqual(Array(ops.dropFirst(4).dropLast()), try PDFDrawing.parse(text, at: point))
        XCTAssertEqual(ops.last, .restore)
        XCTAssertEqual(try read(text, remaining: ops.count), ops)
        XCTAssertThrowsError(try read(text, remaining: ops.count - 1))
    }

    func testUncoloredFormInheritsInkAtEachPlacement() throws {
        let ops = try read("2 2 8 8 re f 1 1 m 12 1 l S")
        let box = PDFImageBox(asset: 1, width: 1_578_762, height: 3_946_906,
                              pixelBoxWidth: 1_578_762, pixelBoxHeight: 3_946_906, vector: ops)
        let special = PGFSpecial(body: .pdfImage(box), source: point)
        var page = BarenPage(widthSP: 12_000_000, heightSP: 12_000_000)
        page.rules = [0, 2_000_000].map { PageRule(xSP: $0, ySP: 5_000_000, widthSP: 0, heightSP: 0, pgf: special) }
        page.paintOrder = [PaintStep(kind: "pgfPageInk", index: 0xff0000), PaintStep(kind: "rule", index: 0),
                           PaintStep(kind: "pgfPageInk", index: 0x0000ff), PaintStep(kind: "rule", index: 1)]
        var pages = [page]
        _ = try PGFDriver.resolve(&pages)
        XCTAssertEqual(pages[0].paths?.map(\.rgb), [0xff0000, 0xff0000, 0x0000ff, 0x0000ff])
    }

    func testResourceStateIsLocalToThisPageAndGraphicsStack() throws {
        let profile = Fixture.stream(Fixture.colorProfile(), fields: "/Alternate /DeviceRGB /N 3 ")
        let data = Fixture.page("""
          /GS1 gs /sRGB cs q 1 g /GS2 gs Q 0.2 0.3 0.4 scn
          /sRGB CS 1 0 0 SCN 1 2 10 12 re B
          """, resources: "/ExtGState <</GS1 7 0 R /GS2 8 0 R>> /ColorSpace <</sRGB 9 0 R>>",
          objects: [Array("<< /Type /ExtGState /ca 0.25 >>".utf8), Array("<< /Type /ExtGState /CA 0.5 >>".utf8),
                    Array("[/ICCBased 10 0 R]".utf8), profile])
        var program = try PDFVectorProgram(page: PDFVectorPage(data), at: point)
        let ops = try program.read()
        XCTAssertTrue(ops.contains(.opacity(0.25, stroke: false)))
        XCTAssertTrue(ops.contains(.opacity(0.5, stroke: true)))
        XCTAssertTrue(ops.contains(.color(try RGBComponents(red: 0.2, green: 0.3, blue: 0.4), stroke: false)))
        XCTAssertTrue(ops.contains(.paint(.fill, thenStroke: true)))
    }

    func testRejectsUnsupportedStateAndUnfinishedDrawing() throws {
        for text in ["Q", "q", "q Q Q q", "1 2 l S", "q 0 0 m Q", "0 0 m W", "0 0 m W S",
                     "0 0 m 0 g S", "1 2 3 4 re", "B", "0 0 0 scn", "/sRGB CS", "/GS1 gs",
                     "0 1 0 rg 1 g 0 0 0 scn", "0 1 0 rg 0 0 0 SCN", "q 1 1 1 rg Q 1 1 1 scn", "[0 0] 0 d",
                     "[] -1 d", "/I1 Do", "BT ET", "2", "0 0 0 0 k", "1 2 3 4 5 6 7 m",
                     String(repeating: "q ", count: 61) + String(repeating: "Q ", count: 61)] {
            XCTAssertThrowsError(try read(text), text)
        }
    }
}
