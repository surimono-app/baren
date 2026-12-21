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

    func testSmallBracedArgumentPreservesTokensAndDelimiterPositions() throws {
        let open = token(.character("[", 1), 1)
        let close = token(.character("]", 2), 3)
        var suppressed = token(.active("!"), 2)
        suppressed.protected = true
        var frozen = suppressed
        frozen.frozenRelax = true
        for body in [[], [a], [suppressed], [frozen], [token(.character("#", 6), 2)],
                     [token(.control("par"), 2)], [token(.character(" ", 10), 2)]] {
            let engine = job([open] + body + [close, tail])
            engine.cancellationCheckAt = 4
            let value = try engine.unexpandedPayload(allowParagraph: true)
            XCTAssertEqual(value.tokens.map(\.symbol), body.map(\.symbol))
            XCTAssertEqual(value.tokens.first?.point, body.first?.point)
            XCTAssertEqual(value.tokens.first?.protected, body.first?.storedToken.protected)
            XCTAssertEqual(value.tokens.first?.frozenRelax, body.first?.frozenRelax)
            XCTAssertEqual(value.markerFree, body.first?.symbol.category != 6)
            XCTAssertEqual(engine.point, close.point)
            XCTAssertEqual(engine.steps, 1)
            XCTAssertEqual(engine.execution.untilPoll, 2 - body.count)
            XCTAssertEqual(try engine.raw()?.point, tail.point)
        }
    }

    func testSmallArgumentKeepsRestrictedReadsAndFrameBoundaries() throws {
        let open = token(.character("{", 1), 1)
        let close = token(.character("}", 2), 3)
        var end = a
        end.alignmentEnd = true
        for (body, reason) in [(token(.control("par"), 2), "Paragraph ended"),
                               (token(.loaderBoundary, 2), "loader boundary"),
                               (end, "Forbidden alignment template end")] {
            let engine = job([open, body, close, tail])
            XCTAssertThrowsError(try engine.argument(allowParagraph: false)) { error in
                XCTAssertTrue(String(describing: error).contains(reason))
            }
            XCTAssertEqual(engine.point, body.point)
            XCTAssertEqual(engine.frames.last?.cursor, 2)
            XCTAssertEqual(engine.restrictedScanDepth, 0)
        }
        let outer = token(.control("outside"), 2)
        let engine = job([open, outer, close])
        engine.assign(outer.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: [],
                                                    optionalFirst: nil, isOuter: true)), global: false)
        XCTAssertThrowsError(try engine.argument()) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden outer control sequence"))
        }
        let split = job([close, tail])
        split.frames.append(TeXFrame([open, a]))
        XCTAssertEqual(try split.argument().map(\.symbol), [a.symbol])
        XCTAssertEqual(try split.raw()?.point, tail.point)
        let nested = job([open, open, close, close, tail])
        XCTAssertEqual(try nested.argument().map(\.symbol), [open.symbol, close.symbol])
        XCTAssertEqual(try nested.raw()?.point, tail.point)
    }

    func testSmallArgumentCostsOneReadEvenWhenItContainsAPoll() throws {
        let open = token(.character("{", 1), 1)
        let close = token(.character("}", 2), 3)
        for tokens in [[open, close], [open, a, close]] {
            for distance in 1...tokens.count + 1 {
                let engine = job(tokens + [tail])
                engine.steps = EngineJob.baseStepLimit - tokens.count - 1
                engine.cancellationCheckAt = engine.steps + distance
                let before = engine.steps
                let value = try engine.argument()
                XCTAssertEqual(value.count, tokens.count - 2)
                XCTAssertEqual(engine.steps - before, 1)
                XCTAssertEqual(engine.frames.last?.cursor, tokens.count)
                XCTAssertEqual(engine.point, close.point)
                let remaining = distance - tokens.count
                XCTAssertEqual(engine.execution.untilPoll,
                               remaining > 0 ? remaining : ExecutionSteps.pollInterval + remaining)
            }
        }
    }

    func testSmallArgumentStopsBeforeEachPollOrHardLimit() async throws {
        let open = token(.character("{", 1), 1)
        let close = token(.character("}", 2), 3)
        for distance in 1...3 {
            let engine = job([open, a, close])
            engine.steps = EngineJob.baseStepLimit - distance
            engine.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try engine.argument()) { error in
                XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(engine.frames.last?.cursor, distance - 1)
        }
        for distance in 1...4 {
            let interrupted = Task.detached { () throws -> [Int] in
                let engine = EngineJob(project: .memory(["main.tex": .text("")]))
                let middle = TeXToken(symbol: .control("relax"),
                                      point: SourcePoint(file: "arg.tex", line: 1, column: 2))
                let frame = TeXFrame([open, middle, close, middle])
                engine.frames = [frame]
                engine.cancellationCheckAt = distance
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    _ = try engine.argument()
                    _ = try engine.raw()
                } catch is CancellationError {
                    return [frame.cursor, engine.steps, frame.cursor == 0 ? 0 : engine.point.column]
                }
                return []
            }
            let state = try await interrupted.value
            XCTAssertEqual(state, [distance - 1, distance == 4 ? 2 : distance, distance - 1])
        }
    }

    func testPlainFrameReturnReadsOneTokenAndKeepsBothPollSites() throws {
        var first = a
        first.protected = true
        for distance in 1...3 {
            let engine = job([first, b])
            let previous = job([first, b])
            engine.frames.append(TeXFrame([]))
            engine.cancellationCheckAt = distance
            previous.cancellationCheckAt = distance
            try previous.spend() // ordinary end-of-list dispatch
            let next = try XCTUnwrap(engine.raw())
            XCTAssertEqual(next.point, try previous.raw()?.point)
            XCTAssertTrue(next.protected)
            XCTAssertEqual(engine.frames.count, 1)
            XCTAssertEqual(engine.steps, 1)
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps,
                           previous.cancellationCheckAt - previous.steps)
            XCTAssertEqual(try engine.raw()?.point, b.point)
        }
    }

    func testFrameReturnDoesNotCombineABoundaryAnEmptyCallerOrAReader() throws {
        let options = job([a])
        let boundary = TeXFrame([])
        boundary.endsOptionBody = true
        options.frames.append(boundary)
        XCTAssertEqual(try options.raw()?.symbol, .loaderBoundary)
        XCTAssertEqual(options.frames.count, 2)
        XCTAssertEqual(options.frames.first?.cursor, 0)
        XCTAssertEqual(try options.raw()?.point, a.point)

        let empty = job([])
        empty.frames.append(TeXFrame([]))
        XCTAssertNil(try empty.raw())
        XCTAssertEqual(empty.steps, 2)
        let reader = job([])
        reader.frames = [TeXFrame(TeXReader(file: "input.tex", text: "ab"), restoreAt: nil), TeXFrame([])]
        XCTAssertEqual(try reader.raw()?.symbol, a.symbol)
        XCTAssertEqual(reader.steps, 2)
        let queued = job([b])
        let action = TeXFrame([])
        action.startsAlignmentEntry = true
        queued.frames.append(action)
        XCTAssertEqual(try queued.raw()?.point, b.point)
        XCTAssertEqual(queued.steps, 2)
    }

    func testFrameReturnStillRunsTheOptionDispatcherBeforeItsStoredTokens() throws {
        let engine = job([a])
        let caller = try XCTUnwrap(engine.frames.first)
        let file = LaTeXFileOptions(name: "sample", ext: "sty", options: [], minimum: nil)
        caller.optionExecution = LaTeXOptionExecution(file, [], restore: nil, processing: false)
        engine.frames.append(TeXFrame([]))
        XCTAssertNil(try engine.raw())
        XCTAssertEqual(caller.cursor, 0)
        XCTAssertTrue(engine.frames.isEmpty)
        XCTAssertEqual(engine.steps, 2)
    }

    func testFrameReturnChecksTheLimitAndCancellationBeforeTheCallerToken() async throws {
        for distance in 1...2 {
            let engine = job([a, b])
            engine.frames.append(TeXFrame([]))
            engine.steps = EngineJob.baseStepLimit - distance
            XCTAssertThrowsError(try engine.raw()) { error in
                XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(engine.frames.count, 3 - distance)
            XCTAssertEqual(engine.frames.first?.cursor, 0)

            let interrupted = Task.detached { () throws -> [Int] in
                let job = EngineJob(project: .memory(["main.tex": .text("")]))
                let caller = TeXFrame([job.controlToken("relax")])
                job.frames = [caller, TeXFrame([])]
                job.cancellationCheckAt = distance
                withUnsafeCurrentTask { $0?.cancel() }
                do { _ = try job.raw() }
                catch is CancellationError { return [job.frames.count, caller.cursor] }
                return []
            }
            let state = try await interrupted.value
            XCTAssertEqual(state, [3 - distance, 0])
        }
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

    func testLetPairDoesNotConsumeSpacesOrTheOperandAfterABadTarget() throws {
        let target = token(.control("store"), 6)
        let active = token(.active("!"), 7)
        let space = token(.character(" ", 10), 8)
        let equals = token(.character("=", 12), 9)
        for first in [target, active] {
            for second in [a, equals, target] {
                let engine = job([first, second])
                let operands = try XCTUnwrap(engine.takeOperandPair(.letAssignment))
                XCTAssertEqual(operands.0.symbol, first.symbol)
                XCTAssertEqual(operands.1.symbol, second.symbol)
                XCTAssertEqual(engine.point, second.point)
            }
        }
        for pair in [[a, b], [target, space], [space, target], [equals, target]] {
            let engine = job(pair)
            XCTAssertNil(try engine.takeOperandPair(.letAssignment))
            XCTAssertEqual(engine.frames.last?.cursor, 0)
            XCTAssertEqual(engine.steps, 0)
        }
        let engine = job([a, target])
        XCTAssertThrowsError(try engine.execute(engine.controlToken("let"))) { error in
            XCTAssertTrue(String(describing: error).contains("Expected a control sequence or active character"))
        }
        XCTAssertEqual(engine.point, a.point)
        XCTAssertEqual(try engine.raw()?.point, target.point)
    }

    func testLetEqualsSourceAndFutureletReplayKeepTheSameOrder() throws {
        let target = token(.control("Store"), 3)
        let equals = token(.character("=", 12), 5)
        let space = token(.character(" ", 10), 6)
        for input in [[target, a], [target, equals, a], [target, equals, space, a], [space, target, space, a]] {
            let engine = job(input + [tail])
            try engine.execute(engine.controlToken("let"))
            XCTAssertTrue(engine.sameMeaning(target, a))
            XCTAssertEqual(try engine.raw()?.point, tail.point)
        }
        let engine = job([target, a, b, tail])
        let frame = try XCTUnwrap(engine.frames.last)
        let before = engine.steps
        try engine.execute(engine.controlToken("futurelet"))
        XCTAssertEqual(engine.steps - before, 2)
        XCTAssertTrue(engine.sameMeaning(target, b))
        XCTAssertTrue(frame === engine.frames.last)
        XCTAssertEqual(frame.cursor, 1)
        for item in [a, b, tail] { XCTAssertEqual(try engine.raw()?.point, item.point) }
    }

    func testFutureletStillRejectsTemplateEndBeforeReadingLookahead() throws {
        let target = token(.control("Store"), 3)
        var action = tail
        action.alignmentEnd = true
        for prefix in [[target], [target, a]] {
            let engine = job(prefix + [action, b])
            XCTAssertThrowsError(try engine.execute(engine.controlToken("futurelet"))) { error in
                XCTAssertTrue(String(describing: error).contains("Inspecting alignment template completion"))
            }
            XCTAssertEqual(engine.frames.last?.cursor, prefix.count + 1)
            XCTAssertEqual(engine.point, action.point)
            XCTAssertEqual(try engine.raw()?.point, b.point)
        }
    }

    func testPollingOnEitherOperandPreservesThePairCostAndNextPoll() throws {
        for distance in 1...3 {
            for assignment in [false, true] {
                let first = assignment ? token(.control("target"), 1) : a
                let scanned = job([first, b, tail]), raw = job([first, b, tail])
                scanned.cancellationCheckAt = distance
                raw.cancellationCheckAt = distance
                let (x, y) = try XCTUnwrap(scanned.scanOperandPair(assignment ? .letAssignment : .ordinary))
                XCTAssertEqual(x.point, try raw.take("first").point)
                XCTAssertEqual(y.point, try raw.take("second").point)
                XCTAssertEqual(scanned.steps, 1)
                XCTAssertEqual(scanned.cancellationCheckAt - scanned.steps, raw.cancellationCheckAt - raw.steps)
                XCTAssertEqual(try scanned.raw()?.point, try raw.raw()?.point)
                XCTAssertEqual(scanned.cancellationCheckAt - scanned.steps, raw.cancellationCheckAt - raw.steps)
            }
        }
        let spaced = job([token(.control("target"), 1), token(.character(" ", 10), 2), tail])
        spaced.cancellationCheckAt = 1
        XCTAssertNil(try spaced.scanOperandPair(.letAssignment))
        XCTAssertEqual(spaced.frames.last?.cursor, 0)
        XCTAssertEqual(spaced.steps, 0)
    }

    func testPollInterruptsBeforeConsumingTheOperandAndKeepsFutureletAtFrameEnd() async throws {
        for distance in 1...2 {
            let interrupted = Task.detached { () throws -> Int in
                let engine = EngineJob(project: .memory(["main.tex": .text("")]))
                let frame = TeXFrame([engine.controlToken("relax"), engine.controlToken("relax")])
                engine.frames = [frame]
                engine.cancellationCheckAt = distance
                withUnsafeCurrentTask { $0?.cancel() }
                do { _ = try engine.scanOperandPair() }
                catch is CancellationError { return frame.cursor }
                return -1
            }
            let cursor = try await interrupted.value
            XCTAssertEqual(cursor, distance - 1)

            let target = token(.control("Store"), 3)
            let engine = job([target, a, b])
            engine.cancellationCheckAt = distance + 1
            try engine.execute(engine.controlToken("futurelet"))
            XCTAssertEqual(engine.steps, 2)
            XCTAssertTrue(engine.sameMeaning(target, b))
            XCTAssertEqual(try engine.raw()?.point, a.point)
            XCTAssertEqual(try engine.raw()?.point, b.point)
            XCTAssertNil(try engine.raw())
        }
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

    func testDefinitionHeadReadsTargetAndBraceTogetherWithoutMovingThePoll() throws {
        let open = token(.character("[", 1), 5), close = token(.character("]", 2), 6)
        for command in ["def", "gdef", "edef", "xdef"] {
            for target in [token(.control("store"), 4), token(.active("!"), 4)] {
                let input = [target, open, close, tail]
                for distance in 1...4 {
                    let engine = job(input), ordinary = job(input)
                    engine.cancellationCheckAt = distance
                    ordinary.cancellationCheckAt = distance
                    try engine.execute(engine.controlToken(command))
                    for _ in 0..<3 { _ = try ordinary.raw() }
                    guard case .macro(let macro)? = engine.getMeaning(target) else { return XCTFail(command) }
                    XCTAssertTrue(macro.body.isEmpty)
                    XCTAssertEqual(engine.steps, 2)
                    XCTAssertEqual(engine.point, close.point)
                    XCTAssertEqual(engine.cancellationCheckAt - engine.steps, ordinary.cancellationCheckAt - ordinary.steps)
                    XCTAssertEqual(try engine.raw()?.point, tail.point)
                }
            }
        }
    }

    func testDefinitionHeadPollInterruptsBeforeAdvancingPastEitherToken() async throws {
        for distance in 1...2 {
            let interrupted = Task.detached { () throws -> Int in
                let engine = EngineJob(project: .memory(["main.tex": .text("")]))
                let open = TeXToken(symbol: .character("{", 1), point: engine.point)
                let frame = TeXFrame([engine.controlToken("store"), open])
                engine.frames = [frame]
                engine.cancellationCheckAt = distance
                withUnsafeCurrentTask { $0?.cancel() }
                do { try engine.execute(engine.controlToken("def")) }
                catch is CancellationError { return frame.cursor }
                return -1
            }
            let cursor = try await interrupted.value
            XCTAssertEqual(cursor, distance - 1)
        }
    }

    func testDefinitionHeadLeavesBadTargetsAndRestrictedScansToTheirOriginalReaders() throws {
        let target = token(.control("store"), 1), open = token(.character("{", 1), 2)
        let bad = job([a, open])
        XCTAssertThrowsError(try bad.execute(bad.controlToken("def")))
        XCTAssertEqual(bad.point, a.point)
        XCTAssertEqual(try bad.raw()?.point, open.point)

        let outer = token(.control("outside"), 8)
        let restricted = job([target, outer, open])
        restricted.assign(outer.symbol, .macro(TeXMacro(prefix: [], delimiters: [], body: [],
                                                       optionalFirst: nil, isOuter: true)), global: false)
        XCTAssertThrowsError(try restricted.execute(restricted.controlToken("def"))) { error in
            XCTAssertTrue(String(describing: error).contains("Forbidden outer control sequence"))
        }
        XCTAssertEqual(restricted.point, outer.point)
        XCTAssertEqual(restricted.restrictedScanDepth, 0)

        for distance in 1...2 {
            let bounded = job([target, open, tail])
            bounded.cancellationCheckAt = Int.max
            bounded.steps = EngineJob.baseStepLimit - distance
            XCTAssertThrowsError(try bounded.execute(bounded.controlToken("def"))) { error in
                XCTAssertTrue(String(describing: error).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(bounded.frames.last?.cursor, distance - 1)
        }
    }
}
