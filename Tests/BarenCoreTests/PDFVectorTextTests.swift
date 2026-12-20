import XCTest
@testable import BarenCore

final class PDFVectorTextTests: XCTestCase {
    private func read(_ content: String, remaining: Int = 4096) throws -> [PDFDrawing] {
        let symbol = Array("<< /Type /Font /Subtype /Type1 /Name /F6 /BaseFont /Symbol >>".utf8)
        let page = try PDFVectorPage(VectorPDFFixture.page(content, resources: "/Font <</F6 7 0 R>>", objects: [symbol]))
        let point = SourcePoint(file: "label.pdf", line: 1, column: 1)
        var program = PDFVectorProgram(page: page, at: point, remaining: remaining)
        return try program.read()
    }

    func testEachAdjustmentUsesTheCurrentTextMatrixAndGlyphAdvance() throws {
        var input = PDFByteReader(Array("1 Tf 0 12 -12 0 36 15 Tm [(L) 20 (q) -10 (A)] TJ ET".utf8)[...])
        let text = try PDFVectorText(font: .symbol, input: &input)
        try input.finish()
        XCTAssertEqual(text.placements.map(\.offset), [0, 666, 1197])
        XCTAssertEqual(try text.transform([0, 0, 0, 500], at: 500), [36, 21, 30, 21])
        XCTAssertEqual(try text.transform([1000, 500], at: 0), [30, 27])
    }

    func testEscapedParenthesesAndSpacesKeepInkAndPosition() throws {
        let ops = try read(#"BT 1 0 0 rg /F6 1 Tf 9 0 0 9 1 2 Tm (\(L \)) Tj ET 1 1 2 2 re f"#)
        XCTAssertEqual(ops.filter { $0 == .paint(.fill, thenStroke: false) }.count, 4)
        XCTAssertTrue(ops.contains(.color(RGBComponents(packed: 0xff0000), stroke: false)))
        XCTAssertTrue(ops.contains { if case .geometry(.curve) = $0 { return true }; return false })
        XCTAssertEqual(try read("BT /F6 1 Tf 1 0 0 1 2 3 Tm ET"), try read(" "))
        XCTAssertThrowsError(try read("BT /F6 1 Tf 9 0 0 9 1 2 Tm (L) Tj ET", remaining: 6))
    }

    func testSpacesAdjustTheFollowingGlyphAndLimitsAreInclusive() throws {
        var input = PDFByteReader(Array(#"1 Tf 9 0 0 9 1 2 Tm (\(L \)) Tj ET"#.utf8)[...])
        let text = try PDFVectorText(font: .symbol, input: &input)
        XCTAssertEqual(text.placements.map(\.offset), [0, 333, 1019, 1269])
        let start = "BT /F6 1 Tf 9 0 0 9 1 2 Tm "
        let full = start + "(" + String(repeating: " ", count: 256) + ") Tj ET "
        XCTAssertNoThrow(try read(String(repeating: full, count: 16)))
        XCTAssertThrowsError(try read(String(repeating: full, count: 16) + start + "( ) Tj ET"))
        let adjustments = start + "[" + String(repeating: "1 ", count: 512)
        XCTAssertNoThrow(try read(adjustments + "] TJ ET"))
        XCTAssertThrowsError(try read(adjustments + "1] TJ ET"))
        XCTAssertThrowsError(try read("BT /F6 65536 Tf 9 0 0 9 0 0 Tm (L) Tj ET"))
    }

    func testRefusesUnresolvedLabelsAndUnexpectedTextState() throws {
        for text in ["BT", "BT 1 g", "BT q", "0 0 m BT /F6 1 Tf 1 0 0 1 0 0 Tm ET S",
                     "BT /F6 1 Tf 0 0 0 1 2 3 Tm ET", "BT /F9 1 Tf 1 0 0 1 2 3 Tm ET",
                     "BT 1 Tc /F6 1 Tf 1 0 0 1 0 0 Tm (L) Tj ET"] {
            XCTAssertThrowsError(try read(text), text)
        }
        let start = "BT /F6 1 Tf 9 0 0 9 1 2 Tm "
        for text in ["(L) Tj", "((L)) Tj ET", "(L", "[(L) x] TJ ET", "[(L)] Tj ET", "(q) TJ ET",
                     "(L) Tj (L) Tj ET", #"(L\p) Tj ET"#, #"(") Tj ET"#, "(" + String(repeating: " ", count: 257) + ") Tj ET"] {
            XCTAssertThrowsError(try read(start + text), text)
        }
    }
}
