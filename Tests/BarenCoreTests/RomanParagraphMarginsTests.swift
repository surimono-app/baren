import BarenParagraph
import XCTest
@testable import BarenCore

final class RomanParagraphMarginsTests: XCTestCase {
    private let size = 10 * scaledPointsPerPoint
    private let breaker = ParagraphLineBreaker(storedBoxes: [:], penalties: PagePenalties())

    private func margins(_ words: [ParagraphWord], level: Int64) -> RomanParagraphMargins {
        var parameters = ParagraphParameters()
        parameters.protrusionLevel = level
        parameters.paragraphMeasureSP = size * 2
        parameters.lineSettings.lastLineFill = TeXGlue(widthSP: 173, stretch: .init(amountSP: 65_536, order: 1))
        let codes: [FontProtrusionCode: Int64] = [
            FontProtrusionCode(name: "cmr10", size: size, slot: 65, right: false): 100,
            FontProtrusionCode(name: "cmr10", size: size, slot: 46, right: true): 250
        ]
        return RomanParagraphMargins(words: words, paragraphParameters: parameters, fontProtrusionCodes: codes, expandedFonts: [:],
                                     firstLaTeXCaseConversionForT1: nil, observeActiveT1ProtrusionEdge: nil)
    }

    func testVerticalOnlyWrappersRequireEverySiblingToBeTransparent() throws {
        let glyph = try letter().fragments[0]
        let point = glyph.source
        var raw = ParagraphWord()
        raw.fragments = [glyph]
        raw.packedSpans[0] = .init(count: 1, height: 2, depth: 0, raw: nil, material: nil,
            boxHeight: nil, boxDepth: nil, shift: 0, runningRules: [:], isVertical: true)
        func enclosed(_ word: ParagraphWord) -> ParagraphWord {
            var wrapper = ParagraphWord()
            wrapper.fragments = word.fragments
            wrapper.packedSpans[0] = .init(count: word.fragments.count, height: 2, depth: 0, raw: word,
                material: nil, boxHeight: nil, boxDepth: nil, shift: 0, runningRules: [:])
            return wrapper
        }
        raw.fragments.append(Fragment(flexGlue: TeXGlue(), text: "", source: point, link: nil, size: size, width: 0))
        XCTAssertTrue(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(enclosed(raw))]))
        raw.fragments[1] = glyph
        XCTAssertFalse(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(enclosed(raw))]))
        raw.fragments[1] = Fragment(text: "", source: point, link: nil, size: size, width: 0)
        raw.fragments[1].formula = InlineFormula(MathBox(widthSP: 0), surround: 0)
        XCTAssertFalse(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
        raw.fragments[1].formula = nil
        raw.fragments[1].mark = .pgf(PGFSpecial(body: .begin, source: point))
        XCTAssertFalse(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
        let scale = try XCTUnwrap(GraphicsScale("0.8"))
        let transform = GraphicsTransformSpecial(body: .beginScale(scale), source: point)
        raw.fragments[1].mark = .pgf(PGFSpecial(body: .pageTransform(transform), source: point))
        XCTAssertTrue(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
        raw.fragments[1].width = 1
        XCTAssertFalse(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
        raw.fragments[1].mark = nil
        raw.fragments[1].explicitKern = true
        XCTAssertTrue(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
        raw.packedSpans[0]?.isDiscretionaryReplacement = true
        XCTAssertFalse(try RomanParagraphMargins.onlyVerticalBoxes([enclosed(raw)]))
    }

    func testFinalPackingUsesBothEdgesEvenWithNonzeroParFillSkip() throws {
        let point = SourcePoint(file: "edges.tex", line: 1, column: 1)
        var word = ParagraphWord()
        word.fragments = [
            Fragment(font: .regular, text: "A", source: point, link: nil, size: size, width: 491_521),
            Fragment(font: .regular, text: ".", source: point, link: nil, size: size, width: 182_045)
        ]
        word.width = 491_521 + 182_045
        for level: Int64 in [1, 2] {
            let margins = margins([word], level: level)
            let result = try margins.selectBreaks(using: breaker, measure: 1, precedingLines: 2)
            XCTAssertEqual(result.breaks.lines.map(\.end), [1])
            XCTAssertNil(result.pieces)
            let packed = try margins.pack(result.breaks.lines, ends: [1], edges: result.edges, firstEdge: result.firstEdge)
            XCTAssertEqual(packed.count, 1)
            let line = try XCTUnwrap(packed.first)
            XCTAssertEqual(line.left, 65_536)
            XCTAssertEqual(line.right, 163_840)
            let available = size * 2 - word.width + line.left + line.right
            XCTAssertEqual(line.shortfall, available - 173)
            var adjustment = line.adjustment
            XCTAssertEqual(try adjustment.width(of: margins.paragraphParameters.lineSettings.lastLineFill), available)
        }
    }

    private func letter(_ font: BarenFontFace = .regular) throws -> ParagraphWord {
        let source = SourcePoint(file: "interior.tex", line: 1, column: 1)
        let width = try StockTextFace.select(font, at: size).shape("i", at: size).width
        var word = ParagraphWord()
        word.width = width
        word.fragments = [Fragment(font: font, text: "i", source: source, link: nil, size: size, width: width)]
        return word
    }

    func testOnlyScoringRequiresObservationOfPotentialTimesEdgesInsideALine() throws {
        var middle = try letter(.psnfss(.ptmr8t))
        var last = try letter()
        middle.gapBefore = scaledPointsPerPoint
        last.gapBefore = scaledPointsPerPoint
        let words = [try letter(), middle, last]
        // At level one the final edges are both CMR. At level two every
        // candidate edge needs its document metric, including the middle word.
        let result = try margins(words, level: 1).selectBreaks(using: breaker, measure: size, precedingLines: 0)
        XCTAssertEqual(result.breaks.lines.map(\.end), [3])
        XCTAssertThrowsError(try margins(words, level: 2).selectBreaks(using: breaker, measure: size, precedingLines: 0)) {
            XCTAssertTrue(String(describing: $0).contains("requires its document metric observation"))
        }
    }

    func testEmptyParagraphAndEmptyWordFailBeforeSelectingEdges() throws {
        let valid = try letter()
        for input: [ParagraphWord] in [[], [ParagraphWord()], [valid, ParagraphWord()]] {
            let margins = margins(input, level: 2)
            XCTAssertThrowsError(try margins.selectBreaks(using: breaker, measure: size, precedingLines: 0)) { error in
                XCTAssertEqual(String(describing: error), String(describing: RomanParagraphMargins.unsupportedMaterial))
            }
        }
    }
}
