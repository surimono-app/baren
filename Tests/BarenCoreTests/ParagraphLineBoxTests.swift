import BarenParagraph
import XCTest
@testable import BarenCore

final class ParagraphLineBoxTests: XCTestCase {
    private let source = SourcePoint(file: "lines.tex", line: 4, column: 7)
    private let measure = LineMeasure(indentSP: -3, widthSP: 20)
    private var glyph: Fragment { Fragment(text: "X", source: source, link: nil, size: 10, width: 6) }

    func testSavedFragmentKeepsItsOwnTailAndRunningRule() {
        let tail = StockTextGlyph(slot: 88, text: "X", width: 6)
        let original = Fragment(stockTail: tail, verticalRule: (nil, 2), text: "",
                                source: source, link: nil, size: 10, width: 6)
        var copy = original
        copy.stockTail?.kernAfter = -1
        copy.resolveRule(height: 7, depth: 9)
        XCTAssertEqual(copy.stockTail?.kernAfter, -1)
        XCTAssertNil(copy.verticalRule)
        XCTAssertTrue(copy.formula?.isRule == true)
        XCTAssertEqual(original.stockTail?.kernAfter, 0)
        XCTAssertNil(original.verticalRule?.height)
        XCTAssertEqual(original.verticalRule?.depth, 2)
        XCTAssertNil(original.formula)
        copy.stockTail = nil
        XCTAssertNil(copy.stockTail)
        XCTAssertEqual(original.stockTail?.slot, 88)
        XCTAssertNil(glyph.stockTail)
    }

    func testLargeOptionalPayloadsStayOutsideTheCommonFragment() {
        XCTAssertNil(MemoryLayout<Fragment>.offset(of: \.japanese))
        XCTAssertNil(MemoryLayout<Fragment>.offset(of: \.leader))
        XCTAssertNil(MemoryLayout<Fragment>.offset(of: \.mark))
        XCTAssertNil(MemoryLayout<Fragment>.offset(of: \.stockTail))
        XCTAssertLessThan(MemoryLayout<PendingMaterial<LayoutMark>>.stride, MemoryLayout<LayoutMark?>.stride)
    }

    func testSavedLinkRetainsRunningDimensionsWhenACopyIsResolved() throws {
        let end = PDFLinkBoundary(start: nil, source: source)
        let original = Fragment(verticalRule: (nil, nil), mark: .pdfLink(end), text: "",
                                source: source, link: nil, size: 10, width: 0)
        var copy = original
        copy.resolveRule(height: 8, depth: 3)
        guard case let .pdfLink(saved) = original.mark, case let .pdfLink(resolved) = copy.mark else {
            return XCTFail("Lost PDF link boundary")
        }
        XCTAssertEqual(saved, end)
        XCTAssertNotNil(original.verticalRule)
        XCTAssertNil(copy.verticalRule)
        XCTAssertEqual(resolved.height, 8)
        XCTAssertEqual(resolved.depth, 3)
    }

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

    func testStoredIndentIsAppliedOnceInBothCoordinateSystems() {
        for indent: Int64 in [-9, 0, 19] {
            let shape = LineMeasure(indentSP: indent, widthSP: 43)
            let selected = ParagraphLinePlan.Line(range: 0..<1, measure: shape, adjustment: nil, margins: nil)
            let line = ParagraphLineBox(selected, in: [ParagraphWord()], outerBox: nil)
            for packed in [true, false] {
                let position = ParagraphLineBox.HorizontalPosition(line, left: 91, defaultWidth: 100, packing: packed)
                XCTAssertEqual(position.measure, shape)
                XCTAssertEqual(position.lineOrigin, 91 + indent)
                XCTAssertEqual(position.paintOrigin, packed ? 91 : 91 + indent)
                let width = position.width(endingAt: position.paintOrigin + 44)
                XCTAssertEqual(width, 44 + indent)
                XCTAssertEqual(position.excess(width: width), 1)
            }
        }
    }

    func testStoredBoxShiftDoesNotMoveTheLineOriginOrTheMargin() {
        var saved = StoredHorizontalBox(id: 1, material: 1, writes: [], width: 28, height: 11, depth: 2)
        saved.placement = .paragraph(indent: -5)
        let selected = ParagraphLinePlan.Line(range: 0..<1, measure: nil, adjustment: nil, margins: nil)
        let line = ParagraphLineBox(selected, in: [ParagraphWord()], outerBox: saved)
        let position = ParagraphLineBox.HorizontalPosition(line, left: 93, defaultWidth: 44, packing: false)
        XCTAssertEqual(position.measure, LineMeasure(indentSP: 0, widthSP: 44))
        XCTAssertEqual(position.lineOrigin, 93)
        XCTAssertEqual(position.paintOrigin, 88)
        XCTAssertEqual(position.width(endingAt: 88 + 28), 23)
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
