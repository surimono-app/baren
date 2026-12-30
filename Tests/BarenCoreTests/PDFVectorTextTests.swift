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

    func testRenderingModeSurvivesTextObjectsAndRestoresWithGraphicsState() throws {
        let label = "BT /F6 1 Tf 12 0 0 12 4 5 Tm (L) Tj ET"
        let outlined = "BT /F6 1 Tf 1 Tr 12 0 0 12 4 5 Tm (L) Tj 0 Tr ET"
        let both = "BT /F6 1 Tf 0 12 -12 0 4 5 Tm 2 Tr [(L) 30 (L)] TJ ET"
        let fill = PDFDrawing.paint(.fill, thenStroke: false)
        let stroke = PDFDrawing.paint(.stroke, thenStroke: false)
        let pair = PDFDrawing.paint(.fill, thenStroke: true)
        let drawing = try read("\(label) \(outlined) \(label) 1 Tr q \(both) \(label) Q \(label)")
        XCTAssertEqual(drawing.filter { if case .paint = $0 { return true }; return false },
                       [fill, stroke, fill, pair, pair, pair, stroke])
        // Changing the text mode must not scale the line width or
        // otherwise change the outline, even with a scaled text matrix.
        XCTAssertEqual(try read("0.5 w \(outlined)"), try read("0.5 w \(label)").map { $0 == fill ? stroke : $0 })
        XCTAssertEqual(try read("BT 1 Tr /F6 1 Tf 12 0 0 12 4 5 Tm (L) Tj ET"), try read(outlined))
    }

    func testTranslucentStrokesRespectTextKnockout() throws {
        func draw(_ content: String, key: String = "CA") throws -> [PDFDrawing] {
            let resources = "/Font <</F6 7 0 R>> /ExtGState <</GS1 8 0 R /GS2 9 0 R>>"
            let objects = [
                "<< /Type /Font /Subtype /Type1 /Name /F6 /BaseFont /Symbol >>",
                "<< /Type /ExtGState /\(key) 0.5 >>", "<< /Type /ExtGState /\(key) 1 >>"
            ].map { Array($0.utf8) }
            let page = try PDFVectorPage(VectorPDFFixture.page(content, resources: resources, objects: objects))
            var program = PDFVectorProgram(page: page, at: SourcePoint(file: "stroke.pdf", line: 1, column: 1))
            return try program.read()
        }
        let overlap = "BT /F6 1 Tf 12 0 0 12 4 20 Tm [(L) 686 (L)] TJ ET"
        let one = "BT /F6 1 Tf 12 0 0 12 4 20 Tm (L) Tj ET"
        let stroke = PDFDrawing.paint(.stroke, thenStroke: false)
        let result = try draw("/GS1 gs 1 Tr " + overlap)
        XCTAssertEqual(result.filter { $0 == stroke }.count, 1)
        let glyph = try PDFVectorGlyph.find(76, in: .symbol)
        let paths = result.filter { if case .geometry(.move) = $0 { return true }; return false }
        XCTAssertEqual(paths.count, 2 * glyph.segments.filter { $0.kind == .move }.count)
        XCTAssertEqual(try draw("/GS1 gs 1 Tr \(one) \(one)").filter { $0 == stroke }.count, 2)
        for key in ["CA", "ca"] {
            XCTAssertThrowsError(try draw("2 Tr /GS1 gs " + overlap, key: key))
            XCTAssertNoThrow(try draw("2 Tr q /GS1 gs Q " + overlap, key: key))
            XCTAssertNoThrow(try draw("2 Tr /GS1 gs /GS2 gs " + overlap, key: key))
        }
    }

    func testRenderingModeRejectsMissingOperandsAndUnsupportedPaint() throws {
        for invalid in ["Tr", "1 2 Tr", "-1 Tr", "0.5 Tr", "3 Tr", "4 Tr", "7 Tr", "8 Tr",
                        "0 0 m 1 Tr S", "1 1 2 2 re W 0 Tr n"] {
            XCTAssertThrowsError(try read(invalid), invalid)
        }
        for text in ["BT /F6 1 Tf 4 Tr 1 0 0 1 0 0 Tm (L) Tj ET",
                     "BT /F6 1 Tf 1 0 0 1 0 0 Tm 7 Tr (L) Tj ET",
                     "BT /F6 1 Tf 1 0 0 1 0 0 Tm (L) Tj 3 Tr ET"] {
            XCTAssertThrowsError(try read(text), text)
        }
        let line = "BT /F6 1 Tf 1 Tr 1 0 0 1 0 0 Tm (L) Tj ET"
        let count = try read(line).count
        XCTAssertNoThrow(try read(line, remaining: count))
        XCTAssertThrowsError(try read(line, remaining: count - 1))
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
