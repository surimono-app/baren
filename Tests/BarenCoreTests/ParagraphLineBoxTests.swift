import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLineBoxTests: XCTestCase {
    private let source = SourcePoint(file: "lines.tex", line: 4, column: 7)
    private let measure = LineMeasure(indentSP: -3, widthSP: 20)
    private var glyph: Fragment { Fragment(text: "X", source: source, link: nil, size: 10, width: 6) }

    func testTwoLinesAccumulateClubAndWidowAndOnlyOneBrokenTerm() {
        var word = ParagraphWord()
        word.hyphenAtBreak = glyph
        word.discretionary = .empty
        var costs = PagePenalties()
        costs.interline = -33
        func value(first: Bool, last: Bool, display: Bool) -> Int64? {
            InterlineBreak(after: word, first: first, beforeLast: last, beforeDisplay: display,
                           penalties: costs, compactHeading: false, canBreakAtGlue: false)?.penalty
        }
        XCTAssertEqual(value(first: true, last: true, display: false), 367)
        XCTAssertEqual(value(first: true, last: true, display: true), 267)
        word.hyphenAtBreak = nil
        XCTAssertEqual(value(first: false, last: false, display: true), 67)
        word.discretionary = nil
        XCTAssertEqual(value(first: false, last: false, display: false), -33)
    }

    func testCancelledPenaltyRequiresAnEligibleGlueBoundary() {
        var word = ParagraphWord()
        var costs = PagePenalties()
        costs.interline = -150
        func boundary(_ eligible: Bool) -> InterlineBreak? {
            InterlineBreak(after: word, first: true, beforeLast: false, beforeDisplay: false,
                           penalties: costs, compactHeading: false, canBreakAtGlue: eligible)
        }
        XCTAssertEqual(boundary(true)?.atGlue, true)
        XCTAssertNil(boundary(false))
        word.lineBreakStarred = true
        XCTAssertNil(boundary(true))
        word.lineBreakStarred = false
        word.lineBreakExtra = TeXGlue()
        XCTAssertNil(boundary(true))
        costs.interline -= 1
        XCTAssertEqual(boundary(false)?.penalty, -1)
        XCTAssertEqual(boundary(false)?.atGlue, false)
    }

    func testOnlyAForbiddenCompactHeadingIsAdjustedBeforeAddingTheClubTerm() {
        var costs = PagePenalties()
        func value(_ compact: Bool) -> Int64? {
            InterlineBreak(after: ParagraphWord(), first: true, beforeLast: false, beforeDisplay: false,
                           penalties: costs, compactHeading: compact, canBreakAtGlue: true)?.penalty
        }
        costs.interline = 10_000
        XCTAssertEqual(value(true), 9_150)
        XCTAssertEqual(value(false), 10_150)
        costs.interline += 1
        XCTAssertEqual(value(true), 10_151)
    }

    func testDimensionsAndSourceUseTheSelectedRangeBeforeDiscardingLeadingMaterial() {
        var prefix = ParagraphWord(), discard = ParagraphWord(), ink = ParagraphWord()
        prefix.height = 23
        discard.emptyDiscardableSegment = true
        discard.fragments = [Fragment(text: "", source: source, link: nil, size: 10, width: 0)]
        ink.height = 11
        ink.depth = 4
        let words = [prefix, discard, ink]
        let selection = ParagraphLinePlan.Line(range: 1..<3, measure: measure, adjustment: nil, margins: nil)
        let box = ParagraphLineBox(selection, in: words, outerBox: nil)
        XCTAssertEqual(ParagraphLineContents(words, in: selection.range).words.startIndex, 2)
        XCTAssertEqual(box.source, source)
        XCTAssertEqual(box.height, 11)
        XCTAssertEqual(box.depth, 4)
        XCTAssertEqual(box.widthContribution(measure: measure, paintedOuterWidth: nil, storedShift: 0), 17)
        XCTAssertEqual(box.widthContribution(measure: measure, paintedOuterWidth: 8, storedShift: 0), 8)
    }

    func testEditedRegisterDimensionsAndRunningRuleExtentSurvivePlacement() {
        var saved = StoredHorizontalBox(id: 1, material: 1, writes: [], width: 27, height: -3, depth: -1)
        saved.placement = .paragraph(indent: 4)
        let selection = ParagraphLinePlan.Line(range: 0..<1, measure: nil, adjustment: nil, margins: nil)
        func line() -> ParagraphLineBox { ParagraphLineBox(selection, in: [ParagraphWord()], outerBox: saved) }
        XCTAssertEqual(line().height, -3)
        XCTAssertEqual(line().depth, -1)
        XCTAssertNil(line().source)
        XCTAssertEqual(line().widthContribution(measure: measure, paintedOuterWidth: 9, storedShift: -2), 29)
        saved = StoredHorizontalBox(id: 2, material: 2, writes: [], representedVerticalNodeType: 3,
                                    hasRunningRuleWidth: true, width: 0, height: 0, depth: 0)
        XCTAssertEqual(line().widthContribution(measure: measure, paintedOuterWidth: 0, storedShift: 0), 0)
        saved.height = 2
        XCTAssertNil(line().widthContribution(measure: measure, paintedOuterWidth: 0, storedShift: 0))
    }
}
