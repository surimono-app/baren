import BarenParagraph
import XCTest
@testable import BarenCore

final class InTextFloatSpacingTests: XCTestCase {
    private let gap = TeXGlue(widthSP: 7, stretch: .init(amountSP: 3, order: 1), shrink: .init(amountSP: 2))
    private let box = NativeFloatBox(children: [.emptyVBox], height: 12,
        source: SourcePoint(file: "main.tex", line: 2, column: 1), operations: [12],
        register: NativeFloatRegister(number: 3, placement: 1, tokens: []))

    func testFirstFloatReducesTopSkipWithoutAddingAPenaltyOrLosingFlex() throws {
        let start = InTextFloatStart.first(height: 12, baselineOffset: 7, topSkip: gap)
        XCTAssertEqual(start.width, 0)
        var flex = PageFlex()
        try flex.add(start.glue)
        XCTAssertEqual(flex, PageFlex(fil: 3, shrink: 2))
        var nodes = [NativeColumnNode.emptyWrite]
        start.append(box, to: &nodes)
        guard nodes.count == 3, case .emptyWrite = nodes[0], case let .glue(skip, nil) = nodes[1],
              case let .inTextFloat(saved) = nodes[2] else { return XCTFail("Lost a leading node or inserted a penalty") }
        XCTAssertEqual(skip, TeXGlue(stretch: gap.stretch, shrink: gap.shrink))
        XCTAssertEqual(saved.operations, [12])
    }

    func testFollowingFloatCancelsOnlyTheLastNonzeroSkipBeforeThePenalty() {
        let start = InTextFloatStart.following(separation: gap, noBreak: false, penalty: -17)
        XCTAssertEqual(start.width, 7)
        let preceding = TeXGlue(widthSP: -5, stretch: .init(amountSP: 8, order: 2), shrink: .init(amountSP: -2))
        var nodes = [NativeColumnNode.glue(preceding)]
        start.append(box, to: &nodes)
        guard nodes.count == 6, case let .glue(cancel, nil) = nodes[1], case .penalty(-17) = nodes[2],
              case let .glue(restored, nil) = nodes[3], case let .glue(actual, nil) = nodes[4],
              case .inTextFloat = nodes[5] else { return XCTFail("Incorrect order around the float penalty") }
        XCTAssertEqual(cancel, TeXGlue(widthSP: 5, stretch: .init(amountSP: -8, order: 2), shrink: .init(amountSP: 2)))
        XCTAssertEqual(restored, preceding)
        XCTAssertEqual(actual, gap)
    }

    func testHeadingAndZeroWidthSkipDoNotProduceCancellationNodes() {
        for noBreak in [false, true] {
            let skip = noBreak ? gap : TeXGlue(stretch: gap.stretch)
            var nodes = [NativeColumnNode.glue(skip)]
            let start = InTextFloatStart.following(separation: gap, noBreak: noBreak, penalty: 17)
            start.append(nil, to: &nodes)
            guard nodes.count == 4, case let .penalty(value) = nodes[1], case .glue = nodes[2],
                  case .unsupported = nodes[3] else { return XCTFail("Missing diagnostic or spurious cancellation") }
            XCTAssertEqual(value, noBreak ? PageBreakCost.forbidden : 17)
        }
    }

    func testPenaltyRestoresPlainGlueAfterALeaderAndLeavesAKernAlone() {
        let leader = VerticalLeader(.rule(width: 17), at: box.source)
        var nodes = [NativeColumnNode.glue(gap, leader: leader)]
        nodes.appendFloatPenalty(37, noBreak: false)
        guard nodes.count == 4, case let .glue(_, saved) = nodes[0], case .penalty(37) = nodes[2],
              case let .glue(restored, nil) = nodes[3] else { return XCTFail("Unexpected leader restoration") }
        XCTAssertTrue(saved === leader)
        XCTAssertEqual(restored, gap)
        nodes.append(.kern(2))
        nodes.appendFloatPenalty(39, noBreak: false)
        guard nodes.count == 6, case .kern(2) = nodes[4], case .penalty(39) = nodes[5] else {
            return XCTFail("Penalty crossed a kern")
        }
    }

    func testVerticalAndInlineReturnsExposeOnlyThePenaltyCut() throws {
        let registered = TeXGlue(widthSP: 5, shrink: .init(amountSP: 1))
        let flexibleZero = TeXGlue(stretch: .init(amountSP: scaledPointsPerPoint))
        for cancellation: (Int64, TeXGlue?)? in [nil, (5, registered), (4, nil), (0, flexibleZero)] {
            let end = InTextFloatEnd(separation: gap, paragraph: cancellation)
            var nodes: [NativeColumnNode] = []
            end.append(to: &nodes)
            XCTAssertEqual(nodes.count, cancellation == nil ? 1 : 2)
            if let (width, detail) = cancellation {
                guard case let .glue(skip, nil)? = nodes.last else { return XCTFail("Missing negative skip") }
                XCTAssertEqual(skip.widthSP, -(detail?.widthSP ?? width))
                XCTAssertEqual(skip.shrink.amountSP, -(detail?.shrink.amountSP ?? 0))
                XCTAssertEqual(skip.stretch.amountSP, -(detail?.stretch.amountSP ?? 0))
                XCTAssertEqual(skip.stretch.order, detail?.stretch.order ?? 0)
            }
            var spacing = PendingVerticalSpacing()
            spacing.appendKern(99, depth: 9)
            try end.apply(to: &spacing, depth: 1)
            XCTAssertEqual(spacing.contributed.width, 8 - (cancellation?.0 ?? 0))
            XCTAssertEqual(spacing.contributed.flex.shrink, 2 - (cancellation?.1?.shrink.amountSP ?? 0))
            XCTAssertEqual(spacing.flex.stretch, -(cancellation?.1?.stretch.amountSP ?? 0))
            XCTAssertEqual(spacing.flex.fil, 3)
            XCTAssertFalse(spacing.canBreakAtGlue)
            XCTAssertFalse(spacing.prefix(holdingLastKern: true).excludesLastKern)
        }
    }
}
