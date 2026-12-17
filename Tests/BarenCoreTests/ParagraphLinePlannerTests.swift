import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLinePlannerTests: XCTestCase {
    private let point = SourcePoint(file: "pass.tex", line: 1, column: 5)
    private let measure = 200 * scaledPointsPerPoint

    private func planner(_ parameters: ParagraphParameters = ParagraphParameters(), preceding: Int = 0,
                         exception: Bool = true) throws -> ParagraphLinePlanner {
        let faces = try LayoutTextMetrics(regular: EngineJob.fixedFontMetrics.get())
        var hyphenator = ParagraphHyphenator()
        if exception { hyphenator.merge(["internationalization": [5]], language: 0) }
        return ParagraphLinePlanner(breaker: ParagraphLineBreaker(storedBoxes: [:], penalties: PagePenalties()),
                                    parameters: parameters, hyphenator: hyphenator, textFaces: faces,
                                    measure: measure, precedingLines: preceding)
    }

    private func input(_ planner: ParagraphLinePlanner) throws -> [ParagraphWord] {
        let size = planner.textFaces.active.size
        return try ["A", "internationalization"].enumerated().map { index, text in
            var word = ParagraphWord()
            word.width = try planner.textFaces.widthOf(text, at: size)
            word.fragments = [Fragment(text: text, source: point, link: nil, size: size, width: word.width)]
            word.hasLeadingInterwordGlue = index != 0
            word.gapBefore = index == 0 ? 0 : planner.textFaces.active.space
            return word
        }
    }

    func testRaggedPassUsesOnlyExceptionsAndRecordsLossBeforeJoiningPieces() throws {
        for exception in [false, true] {
            for capture in [false, true] {
                let planner = try planner(exception: exception)
                var words = try input(planner)
                let plan = try planner.plan(&words, japanese: false, capturing: capture)
                XCTAssertNil(plan.pass)
                XCTAssertNil(plan.first?.margins)
                XCTAssertEqual(plan.map(\.range), [0..<2])
                XCTAssertEqual(words.map { $0.fragments.map(\.text).joined() }, ["A", "internationalization"])
                XCTAssertEqual(plan.hasUnretainedDiscretionaries, capture && exception)
            }
        }
    }

    func testFirstPassLeavesAnAvailableExceptionUntouched() throws {
        for japanese in [false, true] {
            var parameters = ParagraphParameters()
            parameters.usesLineSettings = !japanese
            let planner = try planner(parameters)
            var words = try input(planner)
            let plan = try planner.plan(&words, japanese: japanese, capturing: true)
            XCTAssertEqual(plan.pass, .first)
            XCTAssertFalse(plan.hasUnretainedDiscretionaries)
            XCTAssertEqual(plan.map(\.range), [0..<2])
        }
    }

    func testSeveralLinesKeepTheirOwnShapeAfterAutomaticPiecesAreRejoined() throws {
        var parameters = ParagraphParameters()
        parameters.usesLineSettings = true
        parameters.lineSettings.pretolerance = -1
        parameters.lineSettings.right = TeXGlue(stretch: .init(amountSP: 65_536, order: 1))
        parameters.lineSettings.shape = [LineMeasure(indentSP: 0, widthSP: measure),
                                         LineMeasure(indentSP: 2 * scaledPointsPerPoint, widthSP: measure)]
        let planner = try planner(parameters)
        var words = try input(planner)
        words[1].endsWithExplicitPenalty = true
        words[1].breakPenalty = -10_000
        words += try input(planner)
        let plan = try planner.plan(&words, japanese: false, capturing: true)
        XCTAssertTrue(plan.hasUnretainedDiscretionaries)
        XCTAssertEqual(words.count, 4)
        XCTAssertEqual(plan.map(\.range), [0..<2, 2..<4])
        XCTAssertEqual(plan.compactMap(\.measure), parameters.lineSettings.shape)
        XCTAssertEqual(words[1].breakPenalty, -10_000)
    }

    func testSecondPassUsesOriginalLineNumberAndReturnsRealizedIndices() throws {
        var parameters = ParagraphParameters()
        parameters.usesLineSettings = true
        parameters.lineSettings.pretolerance = -1
        parameters.lineSettings.hangingIndentSP = scaledPointsPerPoint
        parameters.paragraphMeasureSP = measure - 10 * scaledPointsPerPoint
        let planner = try planner(parameters, preceding: 1, exception: false)
        var words = try input(planner)
        let plan = try planner.plan(&words, japanese: false, capturing: true)
        XCTAssertEqual(plan.pass, .hyphenated)
        let line = try XCTUnwrap(plan.first?.measure)
        XCTAssertEqual(line.indentSP, scaledPointsPerPoint)
        XCTAssertEqual(line.widthSP, measure - 11 * scaledPointsPerPoint)
        XCTAssertEqual(words.count, 2)
        XCTAssertEqual(plan.map(\.range), [0..<2])
        XCTAssertTrue(plan.hasUnretainedDiscretionaries)
        XCTAssertEqual(try plan.finalBadness(for: words, settings: parameters.lineSettings, defaultWidth: 1), 0)
    }
}
