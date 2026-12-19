import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphFontExpansionTests: XCTestCase {
    let point = SourcePoint(file: "main.tex", line: 2, column: 4)
    let font = FontInstance(name: "cmr10", size: 655_360)
    let spec = FontExpansion(stretch: 20, shrink: 20, step: 1)

    private func word(_ text: String, gap: Bool = false, face: BarenFontFace = .regular) throws -> ParagraphWord {
        let width = try StockTextFace.select(face, at: font.size).shape(text, at: font.size).width
        var result = ParagraphWord()
        result.fragments = [Fragment(font: face, text: text, source: point, link: nil, size: font.size, width: width)]
        result.width = width
        if gap {
            result.hasLeadingInterwordGlue = true
            result.gapBefore = 196_608
            result.gapStretch = 3996
            result.gapShrink = 4004
        }
        return result
    }

    private func planner(_ level: Int64, width: Int64, fill: Bool, edge: Bool = false) throws -> ParagraphLinePlanner {
        let faces = try LayoutTextMetrics(regular: StockTextFace.select(.regular, at: font.size).metrics,
                                          profile: .computerModern)
        var p = ParagraphParameters()
        p.expansionLevel = level
        p.protrusionLevel = edge ? 2 : 0
        if !fill { p.lineSettings.lastLineFill = TeXGlue() }
        return ParagraphLinePlanner(breaker: .init(storedBoxes: [:], penalties: PagePenalties()),
            parameters: p, hyphenator: ParagraphHyphenator(), textFaces: faces, measure: width, precedingLines: 0)
    }

    func testExpandedRunKeepsKernOriginAndFontCode() throws {
        for level: Int64 in [1, 2] {
            var input = try [word("AV")]
            let second = SourcePoint(file: "other.tex", line: 1, column: 5)
            input[0].fragments[0].origins = [(offset: 1, point: second)]
            let planner = try planner(level, width: input[0].width + 100_000, fill: false)
            let table = FontExpansionTable(fonts: [font: spec], codes: [.init(font: font, slot: 86): 500])
            let plan = try planner.plan(&input, japanese: false, capturing: true, expansionTable: table)
            let line = try XCTUnwrap(plan.first)
            var page = BarenPage(widthSP: 5_000_000, heightSP: 8_000_000)
            try page.appendText(input[0].fragments[0], at: 0, baseline: 500_000, role: "body", textFaces: planner.textFaces)
            XCTAssertEqual(page.runs.map(\.horizontalPermille), [1020, 1010])
            XCTAssertEqual(page.runs.map(\.xSP), [0, 501_351 - 72_819])
            XCTAssertEqual(page.runs.map(\.advanceSP), [501_351, 496_436])
            XCTAssertEqual(page.runs.map(\.source), [point, second])
            XCTAssertEqual(input[0].width, 924_968)
            XCTAssertEqual(line.margins?.shortfall, 85_255)
            XCTAssertEqual(line.margins?.hasExpandedGlyphs, true)
        }
    }

    func testGlueOnlyReceivesThePhysicalResidualOnTheSelectedLine() throws {
        // pdfTeX: A A A, \spaceskip=3pt plus4000sp minus4000sp.
        // The first pair needs 9829sp. Both As grow by 4915sp,
        // leaving -1sp for the interword glue. Parfill wins on line 2.
        let table = FontExpansionTable(fonts: [font: spec])
        for edge in [false, true] {
            var words = try [word("A"), word("A", gap: true), word("A", gap: true)]
            let planner = try planner(2, width: 1_179_650 + 9829 - (edge ? 65_536 : 0), fill: true, edge: edge)
            let protrusion = ParagraphLinePlanner.Protrusion(codes: [
                .init(name: font.name, size: font.size, slot: 65, right: false): 40,
                .init(name: font.name, size: font.size, slot: 65, right: true): 60
            ], expandedFonts: table.fonts, firstLaTeXCaseConversionForT1: nil, observeActiveT1ProtrusionEdge: nil)
            let plan = try planner.plan(&words, japanese: false, capturing: false,
                                        protrusion: edge ? protrusion : nil, expansionTable: table)
            XCTAssertEqual(plan.map(\.range), [0..<2, 2..<3])
            XCTAssertEqual(words.map(\.width), [496_436, 496_436, 491_521])
            let first = try XCTUnwrap(plan.first)
            XCTAssertEqual(first.margins?.shortfall, -1)
            var placement = try ParagraphLinePlacement(line: first, origin: 0, leftSkip: .init())
            _ = try placement.place(words[0].fragments[0], height: 0, depth: 0)
            try placement.addSpace(before: words[1])
            XCTAssertEqual(placement.x, 693_043 - (edge ? 26_214 : 0))
            XCTAssertNil(words[2].fragments[0].expandedGlyphs)
            XCTAssertEqual(first.margins?.hasExpandedGlyphs, true)
            XCTAssertEqual(plan.last?.margins?.hasExpandedGlyphs, false)
        }
    }

    func testFontKernParticipatesInCapacityButNotPhysicalSubstitution() throws {
        // pdfTeX, \hsize=\wd0 +/- 4300sp, \setbox0=\hbox{AV}, \parfillskip=0pt.
        // Omitting the -72819sp kern from capacity would give 4 instead of 5.
        for sign: Int64 in [-1, 1] {
            var words = try [word("AV")]
            let table = FontExpansionTable(fonts: [font: spec])
            let planner = try planner(2, width: words[0].width + sign * 4300, fill: false)
            let plan = try planner.plan(&words, japanese: false, capturing: false, expansionTable: table)
            let glyphs = try XCTUnwrap(words[0].fragments[0].expandedGlyphs)
            XCTAssertEqual(glyphs.map(\.rate), [sign * 5, sign * 5])
            XCTAssertEqual(glyphs[0].glyph.kernAfter, -72_819)
            XCTAssertEqual(words[0].width, sign > 0 ? 915_139 : 905_307)
            XCTAssertEqual(plan.first?.margins?.shortfall, sign * -616)
        }
    }

    func testEmptyProtrusionCodesAndAmbiguousGlue() throws {
        var words = try [word("A"), word("A", gap: true)]
        let planner = try planner(2, width: 1_179_651, fill: false, edge: true)
        let empty = ParagraphLinePlanner.Protrusion(codes: [:], expandedFonts: [:], firstLaTeXCaseConversionForT1: nil,
                                                   observeActiveT1ProtrusionEdge: nil)
        let plain = try planner.plan(&words, japanese: false, capturing: false, protrusion: empty)
        XCTAssertEqual(plain.first?.margins?.shortfall, 1)
        let table = FontExpansionTable(fonts: [font: spec])
        XCTAssertThrowsError(try planner.plan(&words, japanese: false, capturing: false, expansionTable: table)) {
            XCTAssertTrue(String(describing: $0).contains("indeterminate glue"))
        }
    }

    func testScoringRequiresCompatibleUsedFontsAndPreservesDisabledSides() throws {
        let words = try [word("A"), word("V", gap: true, face: .sans)]
        let sans = FontInstance(name: "cmss10", size: font.size)
        var table = FontExpansionTable(fonts: [font: .init(stretch: 20, shrink: 0, step: 1),
                                               sans: .init(stretch: 0, shrink: 10, step: 1)])
        XCTAssertNil(try ParagraphFontExpansion([word("A", face: .bold)], table: table, scoring: true))
        let expansion = try XCTUnwrap(ParagraphFontExpansion(words, table: table, scoring: true))
        XCTAssertEqual(expansion.stretchSteps, 20)
        XCTAssertEqual(expansion.shrinkSteps, 10)
        for other in [FontExpansion(stretch: 20, shrink: 10, step: 5), .init(stretch: 30, shrink: 10, step: 1)] {
            table.fonts[sans] = other
            XCTAssertThrowsError(try ParagraphFontExpansion(words, table: table, scoring: true))
            XCTAssertNotNil(try ParagraphFontExpansion(words, table: table, scoring: false))
        }
    }
}
