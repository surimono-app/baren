import XCTest
@testable import BarenCore

final class LayoutTextMetricsTests: XCTestCase {
    private let size = 10 * scaledPointsPerPoint

    private func bundled() throws -> LayoutTextMetrics {
        try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
    }

    func testMeasuringAlternativesDoesNotSelectOrRememberThem() throws {
        var faces = try bundled()
        try faces.selectSize(size, font: .italic)
        let measured = try faces.scaled(.bold, at: size + 1)
        XCTAssertEqual(measured.size, size + 1)
        XCTAssertEqual(measured.font, .bold)
        XCTAssertEqual(faces.active.font, .italic)
        XCTAssertEqual(faces.active.size, size)
        XCTAssertEqual(faces.cache.count, 2)
        for invalid: Int64 in [0, -1, 1 << 27] {
            XCTAssertThrowsError(try faces.selectSize(invalid, font: .regular))
        }
        // The bundled profile has no sans face. Failure must leave the old selection intact.
        XCTAssertThrowsError(try faces.selectSize(size, font: .sans))
        XCTAssertEqual(faces.active.font, .italic)
        XCTAssertEqual(faces.active.size, size)
        XCTAssertEqual(faces.cache.count, 2)
    }

    func testReusingLineAndColumnMeasurementsLeavesActiveFontAlone() throws {
        var first = try bundled()
        try first.selectSize(size, font: .bold)
        var column = first
        try column.selectSize(size + 1, font: .italic)
        XCTAssertEqual(first.cache.count, 2)
        var second = try bundled()
        try second.selectSize(size + 2, font: .slanted)
        second.mergeCache(column.cache)
        XCTAssertEqual(second.cache.count, 4)
        XCTAssertEqual(second.active.font, .slanted)
        XCTAssertEqual(second.active.size, size + 2)
        second.replaceCache(with: first.cache)
        XCTAssertEqual(second.cache.count, 2)
        XCTAssertEqual(second.active.font, .slanted)
        XCTAssertEqual(second.active.size, size + 2)
        try second.selectSize(size)
        XCTAssertEqual(second.active.font, .slanted)
        XCTAssertEqual(second.cache.count, 3)
        XCTAssertEqual(first.cache.count, 2)
    }

    func testCombiningIndependentlyMeasuredLinesCannotGrowTheCachePastItsLimit() throws {
        var first = try bundled()
        var second = try bundled()
        for delta: Int64 in 1...31 {
            try first.selectSize(size + delta, font: .bold)
            try second.selectSize(size + delta, font: .italic)
        }
        var page = try bundled()
        try page.selectSize(size, font: .slanted)
        for line in [first, second, first] {
            page.mergeCache(line.cache)
            XCTAssertEqual(page.cache.count, 32)
            XCTAssertEqual(page.active.font, .slanted)
        }
        // The alternative sizes still have to work after the cache fills.
        try page.selectSize(size + 1, font: .italic)
        let expected = try second.scaled(.italic, at: size + 1)
        XCTAssertEqual(page.active, expected)
        first.replaceCache(with: page.cache)
        XCTAssertEqual(first.cache.count, 32)
        XCTAssertEqual(first.active.font, .bold)
    }

    func testRecomputedStockFaceMatchesTheCompleteStoredMeasurements() throws {
        let metrics = try StockTextFace.select(.regular, at: size).metrics
        var full = LayoutTextMetrics(regular: metrics, profile: .computerModern)
        var other = full
        // A declared physical font can be scaled independently of the
        // discrete optical sizes of the generic bold family.
        for delta: Int64 in 1...31 { try full.selectSize(size + delta, font: .computerModern("cmbx10")) }
        try other.selectSize(12 * scaledPointsPerPoint, font: .italic)
        full.mergeCache(other.cache)
        XCTAssertEqual(full.cache.count, 32)
        try full.selectSize(12 * scaledPointsPerPoint, font: .italic)
        try other.selectSize(size, font: .regular)
        XCTAssertEqual(full.active, try other.scaled(.italic, at: 12 * scaledPointsPerPoint))
        XCTAssertThrowsError(try full.selectSize(size + 1, font: .bold))
    }

    func testOffsetsFromActiveCachedAndFallbackFacesAfterCacheFills() throws {
        var faces = try bundled()
        let regular = faces.regular
        let bold = try EngineJob.metrics(for: .bold, regular: regular)
        for delta: Int64 in 1...40 { try faces.selectSize(size + delta, font: .bold) }
        XCTAssertEqual(faces.cache.count, 32)
        XCTAssertEqual(faces.active.size, size + 40)
        for delta: Int64 in [40, 1, 32, 41] {
            let w = try XCTUnwrap(bold.width(of: 65, at: size + delta))
            XCTAssertEqual(try faces.glyphOffsets("AA", at: size + delta, font: .bold), [0, w])
        }
        let uncached = try faces.scaled(.italic, at: size + 42)
        XCTAssertEqual(uncached.font, .italic)
        XCTAssertEqual(uncached.size, size + 42)
        XCTAssertEqual(faces.active.font, .bold)
        XCTAssertEqual(faces.active.size, size + 40)
        let w = try XCTUnwrap(regular.width(of: 65, at: size))
        XCTAssertEqual(try faces.glyphOffsets("AA", at: size), [0, w])
        XCTAssertNil(try faces.glyphOffsets("A", at: size))
        XCTAssertThrowsError(try faces.glyphOffsets("A\n", at: size))
        XCTAssertThrowsError(try faces.widthOf("日", at: size))
        XCTAssertEqual(faces.cache.count, 32)
    }

    func testStandardFrameReusesMeasurementsWithoutAdoptingTheBoxFont() throws {
        var material = try ParagraphLayout.start(profile: .computerModern)
        try material.consume(.fontFace(.italic))
        var frame = try ParagraphLayout.start(profile: .computerModern)
        try frame.consume(.fontFace(.bold))
        _ = try frame.composeNativeCustomStandardPage(nil, material: material, writes: [], replacements: [:],
            allowNavigation: false, destinationsAtWrites: [:], number: 1, marks: TeXMarkSnapshot(),
            dimensions: StandardOutputDimensions(goal: 20 * size, total: 0), physicalCount: 0, changedEmptyFieldID: nil)
        let point = SourcePoint(file: "frame.tex", line: 1, column: 1)
        let next = try frame.build(EngineResult(events: [.text("B", point), .paragraph], inputs: [], messages: []))
        XCTAssertEqual(next.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.texFont), ["cmbx10"])
    }

    func testStockAdvancesAccountForLigaturesAndKerns() throws {
        let regular = try StockTextFace.select(.regular, at: size)
        let faces = LayoutTextMetrics(regular: regular.metrics, profile: .computerModern)
        let text = "officeAV"
        // LaTeX and pdfLaTeX, article 10pt: \setbox0=\hbox{officeAV}\number\wd0
        // The same letters separated by empty groups measure 2,475,810 sp.
        XCTAssertEqual(try faces.widthOf(text, at: size), 2_366_581)
        XCTAssertNil(try faces.glyphOffsets(text, at: size))
    }
}
