import BarenParagraph
import XCTest
@testable import BarenCore

final class PageTextTests: XCTestCase {
    private let point = SourcePoint(file: "main.tex", line: 3, column: 5)
    private let size = 10 * scaledPointsPerPoint

    private func faces() throws -> LayoutTextMetrics {
        let regular = try StockTextFace.select(.regular, at: size)
        return LayoutTextMetrics(regular: regular.metrics, profile: .computerModern)
    }

    func testCapturedFragmentsKeepSignedGapsAndFreezeOnlyTheCopy() {
        let glue = TeXGlue(widthSP: 30, stretch: .init(amountSP: 5))
        let source = Fragment(flexGlue: glue, text: "", source: point, link: nil, size: 42, width: 30)
        var line = ParagraphWord()
        line.appendFixed(source, at: 12, gapSize: size)
        line.appendFixed(source, at: 42, gapSize: size)
        line.appendFixed(source, at: 68, gapSize: size)
        XCTAssertEqual(line.width, 98)
        XCTAssertEqual(line.fragments.map(\.width), [12, 30, 30, -4, 30])
        XCTAssertEqual(line.fragments.map(\.size), [size, 42, 42, size, 42])
        XCTAssertTrue(line.fragments.allSatisfy { $0.flexGlue == nil && $0.source == point })
        XCTAssertEqual(source.flexGlue, glue)
    }

    func testOrdinaryFragmentsDoNotReserveAnInlineOverprint() {
        let fragment = Fragment(text: "A", source: point, link: nil, size: size, width: 20)
        XCTAssertNil(fragment.encodedGlyph)
        let storage = MemoryLayout.stride(ofValue: fragment.encoded)
        XCTAssertEqual(storage, MemoryLayout<UnsafeRawPointer>.stride)
        XCTAssertNil(MemoryLayout<Fragment>.offset(of: \.encodedGlyph))
    }

    func testOverprintPreservesOrderAtTheSuppliedBaselineAndTheOuterRole() throws {
        for after in [false, true] {
            var page = BarenPage(widthSP: 500, heightSP: 600)
            page.trackPaintOrder()
            var glyph = EncodedTextGlyph(font: "base", slot: 65, text: "A", width: 20, height: 8, depth: 0)
            glyph.overprint = .init(slot: 19, x: -2, y: -7, width: 4, font: "accent", size: 44, afterBase: after)
            glyph.originX = 3
            glyph.paintWidth = 17
            let fragment = Fragment(encoded: .init(glyph), role: "caption", font: .italic, text: "", source: point,
                                    link: "#alpha", size: 40, width: 20)
            glyph.overprint = nil
            glyph.originX = 0
            glyph.paintWidth = nil
            try page.appendText(fragment, at: 100, baseline: 220, role: "header", textFaces: faces())
            XCTAssertEqual(page.paintOrder, [PaintStep(kind: "run", index: 0), PaintStep(kind: "run", index: 1)])
            XCTAssertEqual(page.runs.compactMap(\.texSlot), after ? [65, 19] : [19, 65])
            let ordered = after ? page.runs : Array(page.runs.reversed())
            XCTAssertEqual(ordered.compactMap(\.texFont), ["base", "accent"])
            XCTAssertEqual(ordered.map(\.xSP), [103, 98])
            XCTAssertEqual(ordered.map(\.ySP), [220, 213])
            XCTAssertEqual(ordered.map(\.advanceSP), [17, 4])
            XCTAssertEqual(ordered.map(\.sizeSP), [40, 44])
            XCTAssertTrue(ordered.allSatisfy {
                $0.source == point && $0.role == "header" && $0.fontFace == .italic && $0.link == "#alpha"
            })
        }
    }

    func testRejectsUnresolvedMaterialAndInvalidScalarsBeforePainting() throws {
        let metrics = try faces()
        var page = BarenPage(widthSP: 500, heightSP: 600)
        page.trackPaintOrder()
        let font = JapaneseFontSelection(name: "upjisr-h", sizeSP: size)
        var fragment = Fragment(text: "A", source: point, link: nil, size: size, width: 30)
        fragment.verticalAdjustment = 12
        XCTAssertThrowsError(try page.appendText(fragment, at: 1, baseline: 2, role: "body", textFaces: metrics)) {
            XCTAssertTrue(String(describing: $0).contains("Unexpected non-text material"))
        }
        fragment.verticalAdjustment = nil
        fragment.japanese = JapaneseGlyph(code: 0xd800, font: font, category: 16, postPenalty: 0)
        XCTAssertThrowsError(try page.appendText(fragment, at: 1, baseline: 2, role: "body", textFaces: metrics)) {
            XCTAssertTrue(String(describing: $0).contains("U+D800"))
        }
        XCTAssertEqual(page.paintOrder, [])
        XCTAssertTrue(page.runs.isEmpty)
    }

    func testLigatureKeepsTheFirstSourceAndConsumesBothLettersBeforeTheNextGlyph() throws {
        let other = SourcePoint(file: "nested.tex", line: 9, column: 1)
        let third = SourcePoint(file: "nested.tex", line: 9, column: 2)
        let origins = [(0, point), (1, other), (2, third)]
        let fragment = Fragment(origins: origins, role: "caption", text: "fiA", source: point,
                                link: nil, size: size, width: 0)
        var page = BarenPage(widthSP: 10 * size, heightSP: 2 * size)
        try page.appendText(fragment, at: 123, baseline: size, role: "body", textFaces: faces())
        XCTAssertEqual(page.runs.compactMap(\.texSlot), [12, 65])
        XCTAssertEqual(page.runs.compactMap(\.source), [point, third])
        XCTAssertEqual(page.runs.map(\.role), ["caption", "caption"])
        let ligature = try XCTUnwrap(page.runs.first)
        XCTAssertEqual(page.runs.map(\.xSP), [123, 123 + ligature.advanceSP])
    }
}
