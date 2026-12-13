import XCTest
@testable import BarenCore

final class OperandPairTests: XCTestCase {
    private func token(_ symbol: TeXSymbol, _ column: Int) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "operands.tex", line: 2, column: column))
    }

    private var a: TeXToken { token(.character("a", 11), 1) }
    private var b: TeXToken { token(.character("b", 11), 2) }
    private var tail: TeXToken { token(.control("relax"), 4) }

    private func job(_ tokens: [TeXToken]) -> EngineJob {
        let job = EngineJob(project: .memory(["main.tex": .text("")]))
        job.frames = [TeXFrame(tokens)]
        return job
    }

    func testPairedReadRetainsFlagsPositionsAndRemainingPollDistance() throws {
        var first = a, second = b
        first.protected = true
        second.frozenRelax = true
        let body = [first, second, tail]
        let segments = TeXTokenSegments([body[..<1], body[1..<2], body[2...]])
        let splice = TeXTokenSplice(prefix: body[..<1], argument: body[1..<2], suffix: body[2...])
        for frame in [TeXFrame(body), TeXFrame(segments), TeXFrame(splice)] {
            let fast = job([]), slow = job(body)
            fast.frames = [frame]
            fast.cancellationCheckAt = 3
            slow.cancellationCheckAt = 3
            let (x, y) = try XCTUnwrap(fast.takeOperandPair())
            XCTAssertTrue(x.protected)
            XCTAssertTrue(y.frozenRelax)
            XCTAssertEqual(x.point, try slow.take("first").point)
            XCTAssertEqual(y.point, try slow.take("second").point)
            XCTAssertEqual(fast.point, slow.point)
            XCTAssertEqual(fast.steps, 1)
            XCTAssertEqual(slow.steps, 2)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
            XCTAssertEqual(try fast.raw()?.point, try slow.raw()?.point)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, slow.cancellationCheckAt - slow.steps)
        }
    }

    func testPairNeverLooksThroughInputOrLoaderAndAlignmentActions() throws {
        var split = token(.character("é", 12), 8)
        split.spelling = .utf8Scalar
        var action = tail
        action.alignmentEnd = true
        let boundary = token(.loaderBoundary, 9)
        for invalid in [split, action, boundary] {
            for tokens in [[invalid, b], [a, invalid]] {
                let engine = job(tokens)
                XCTAssertNil(try engine.takeOperandPair())
                XCTAssertEqual(engine.frames.last?.cursor, 0)
                XCTAssertEqual(engine.steps, 0)
            }
        }
        let aligned = job([a, b])
        aligned.primitiveAlignmentEntry = PrimitiveAlignmentEntry(after: [])
        XCTAssertNil(try aligned.takeOperandPair())
        XCTAssertEqual(aligned.frames.last?.cursor, 0)
        let separated = job([b])
        separated.frames.append(TeXFrame([a]))
        XCTAssertNil(try separated.takeOperandPair())
        XCTAssertEqual(try separated.raw()?.point, a.point)
        XCTAssertEqual(try separated.raw()?.point, b.point)
        let source = job([])
        source.frames = [TeXFrame(TeXReader(file: "input.tex", text: "ab"), restoreAt: nil)]
        XCTAssertNil(try source.takeOperandPair())
        XCTAssertEqual(try source.raw()?.symbol, a.symbol)
    }

    func testSecondOperandBoundaryAndOuterErrorUseTheOrdinaryPosition() throws {
        let boundary = token(.loaderBoundary, 9)
        let engine = job([a, boundary])
        XCTAssertThrowsError(try engine.expandOne(engine.controlToken("expandafter"))) { error in
            XCTAssertTrue(String(describing: error).contains("Incomplete expandafter second operand at loader boundary"))
        }
        XCTAssertEqual(engine.point, boundary.point)
        let outer = token(.control("outerword"), 7)
        let restricted = job([a, outer])
        restricted.assign(outer.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: [],
                                                        optionalFirst: nil, isOuter: true)), global: false)
        restricted.restrictedScanDepth = 1
        XCTAssertNil(try restricted.takeOperandPair())
        XCTAssertThrowsError(try restricted.expandOne(restricted.controlToken("expandafter"))) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden outer control sequence"))
        }
        XCTAssertEqual(restricted.point, outer.point)
    }

    func testPollAndExecutionLimitFallBackBeforeTheFirstRead() throws {
        for distance in 1...2 {
            let polling = job([a, b])
            polling.cancellationCheckAt = distance
            XCTAssertNil(try polling.takeOperandPair())
            XCTAssertEqual(polling.frames.last?.cursor, 0)
            let bounded = job([a, b])
            bounded.cancellationCheckAt = Int.max
            bounded.steps = EngineJob.baseStepLimit - distance
            XCTAssertNil(try bounded.takeOperandPair())
            XCTAssertThrowsError(try bounded.expandOne(bounded.controlToken("expandafter"))) { error in
                XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(bounded.frames.last?.cursor, distance - 1)
        }
    }

    func testIfxStillReadsTheCurrentDefinitionsAndExpandafterPushesInOrder() throws {
        let one = token(.control("One"), 1), two = token(.control("Two"), 2)
        let stop = token(.control("fi"), 5)
        let engine = job([one, two, tail, stop])
        let type = try XCTUnwrap(engine.conditionalCode("ifx"))
        try engine.evaluateCondition("ifx", type: type, depth: nil)
        XCTAssertEqual(engine.steps, 1)
        XCTAssertEqual(try engine.raw()?.point, tail.point)
        engine.conditions.removeAll()
        let macro = TeXMacro(prefix: [], delimiters: [], body: [b], optionalFirst: nil)
        engine.assign(two.symbol, .macro(macro), global: false)
        engine.frames = [TeXFrame([one, two, tail, stop])]
        try engine.evaluateCondition("ifx", type: type, depth: nil)
        XCTAssertEqual(engine.point, stop.point)
        XCTAssertTrue(engine.conditions.isEmpty)
        engine.frames = [TeXFrame([one, two, tail])]
        XCTAssertTrue(try engine.expandOne(engine.controlToken("expandafter")))
        XCTAssertEqual(try engine.raw()?.point, one.point)
        XCTAssertEqual(try engine.raw()?.point, b.point)
        XCTAssertEqual(try engine.raw()?.point, tail.point)
    }
}
