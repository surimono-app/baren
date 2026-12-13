import Foundation
import XCTest
@testable import BarenCore

final class ConditionalJumpTests: XCTestCase {
    private func job() -> EngineJob {
        EngineJob(project: .memory(["main.tex": .text("")]))
    }

    private func token(_ symbol: TeXSymbol, _ column: Int = 1) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "skip.tex", line: 7, column: column))
    }

    private var other: [TeXToken] { Array(repeating: token(.control("relax")), count: 6) }
    private var end: TeXToken { token(.control("fi"), 80) }
    private var split: TeXToken { token(.control("else"), 40) }
    private var marker: TeXToken { token(.character("#", 6)) }
    private var first: [TeXToken] { [marker, token(.character("1", 12))] }

    private func definition(_ body: [TeXToken], in engine: EngineJob, parameter: Bool = false) throws -> TeXMacro {
        var macro = TeXMacro(prefix: [], delimiters: parameter ? [[]] : [], body: body, optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        return macro
    }

    private func start(_ macro: TeXMacro, in engine: EngineJob, argument: [TeXToken]? = nil) throws {
        var input: [TeXToken] = []
        if let argument { input = [token(.character("{", 1))] + argument + [token(.character("}", 2))] }
        engine.frames = [TeXFrame(input)]
        engine.conditions.removeAll()
        try engine.macroCall(macro)
        _ = try engine.beginCondition(type: 0)
    }

    @discardableResult
    private func skip(_ engine: EngineJob, stopAtElse: Bool = true, branches: Int64 = 0) throws -> Int {
        let before = engine.steps
        try engine.skipBranch(stopAtElse: stopAtElse, branchesToSkip: branches)
        return engine.steps - before
    }

    func testOnlyASecondScanCanJumpAndTheTerminatorStillUsesRaw() throws {
        let engine = job()
        let inside = [token(.control("ifx")), split, end]
        let macro = try definition(other + inside + [split, end], in: engine)
        for (stop, cost) in [(true, 10), (true, 2), (false, 11), (false, 2)] {
            try start(macro, in: engine)
            engine.cancellationCheckAt = engine.steps + 3
            XCTAssertEqual(try skip(engine, stopAtElse: stop), cost)
            XCTAssertEqual(engine.cancellationCheckAt - engine.steps, EngineJob.cancellationInterval + 3 - (stop ? 10 : 11))
            XCTAssertEqual(engine.point, stop ? split.point : end.point)
            XCTAssertEqual(engine.conditions.count, stop ? 1 : 0)
            XCTAssertEqual(engine.frames.last?.cursor, stop ? 10 : 11)
        }
    }

    func testChangingAliasRoleInvalidatesSkipsEvenInSavedGroups() throws {
        let engine = job()
        let active = TeXSymbol.active("~")
        let close = token(active, 12)
        let macro = try definition(other + [close, split, end, end], in: engine)
        engine.assign(active, .alias(.control("iftrue")), global: false)
        for cost in [10, 2] {
            try start(macro, in: engine)
            XCTAssertEqual(try skip(engine), cost)
            XCTAssertTrue(engine.conditions.isEmpty)
            engine.assign(active, .alias(.control("iffalse")), global: false)
            engine.assign(.control("unused"), .characterConstant(1), global: false)
        }
        engine.saved.append(engine.state)
        engine.assign(active, .alias(.control("fi")), global: true)
        engine.state = try XCTUnwrap(engine.saved.popLast())
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertEqual(engine.point, close.point)
        XCTAssertEqual(try engine.raw()?.symbol, split.symbol)

        engine.state.definitions.removeValue(forKey: active)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        XCTAssertEqual(engine.point, split.point)
        XCTAssertEqual(engine.conditions.count, 1)
    }

    func testLocalShadowAndBodyOrFrameChangesDiscardStaleSpans() throws {
        let engine = job()
        var macro = try definition(other + [split, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        let saved = engine.state
        engine.assign(.control("relax"), .alias(.control("fi")), global: false)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 1)
        engine.state = saved
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 2)
        try start(macro, in: engine)
        let frame = try XCTUnwrap(engine.frames.last)
        frame.tokens = [end] + other + [end]
        XCTAssertNil(frame.conditionalEdges)
        XCTAssertEqual(try skip(engine), 1)
        try macro.editBody(in: engine) { $0[1] = self.end }
        XCTAssertNil(macro.conditionalEdges)
        try macro.validateDefinition(in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 2)
        XCTAssertEqual(engine.frames.last?.cursor, 2)
        XCTAssertTrue(engine.conditions.isEmpty)
    }

    func testBothLiteralEndsWorkButNoParameterOrDoubledMarkerIsCrossed() throws {
        let engine = job()
        let macro = try definition(other + [end] + first + other + [end], in: engine, parameter: true)
        for n in [0, 1, 200] {
            try start(macro, in: engine, argument: Array(repeating: split, count: n))
            XCTAssertEqual(try skip(engine), n == 0 ? 7 : 2)
            for _ in 0..<n { XCTAssertEqual(try engine.raw()?.symbol, split.symbol) }
            _ = try engine.beginCondition(type: 0)
            XCTAssertEqual(try skip(engine), n == 0 ? 7 : 2)
            XCTAssertTrue(engine.conditions.isEmpty)
        }
        for parameter in [true, false] {
            let body = other + (parameter ? first : [marker, marker]) + other + [end]
            let crossed = try definition(body, in: engine, parameter: parameter)
            for last in [false, true] {
                let argument = last ? [split] : []
                try start(crossed, in: engine, argument: parameter ? argument : nil)
                XCTAssertEqual(try skip(engine), parameter ? (last ? 7 : 13) : 14)
                XCTAssertEqual(engine.conditions.count, last && parameter ? 1 : 0)
            }
        }
    }

    func testCompletedInputFramesExposeTheSameSkipWithAndWithoutAJump() throws {
        let engine = job()
        let macro = try definition(other + [split, end], in: engine)
        for cost in [9, 4] {
            try start(macro, in: engine)
            engine.frames.append(TeXFrame([]))
            engine.frames.append(TeXFrame([]))
            XCTAssertEqual(try skip(engine), cost)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(engine.conditions.count, 1)
        }
    }

    func testOrCountAndInputBoundaryRemainLive() throws {
        let engine = job()
        let separator = token(.control("or"), 32)
        let macro = try definition(other + [separator, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine, branches: 1), 7)
        XCTAssertEqual(engine.point, separator.point)
        XCTAssertEqual(engine.conditions.count, 1)
        let unfinished = try definition(other + other, in: engine)
        for terminator in [end, split] {
            try start(unfinished, in: engine)
            engine.frames.insert(TeXFrame([terminator]), at: 0)
            XCTAssertEqual(try skip(engine), 14)
            XCTAssertEqual(engine.point, terminator.point)
        }
        XCTAssertEqual(engine.branchJumps.count, 1)
    }

    func testNewOuterAndForbiddenTokensStillFail() throws {
        let engine = job()
        let name = TeXSymbol.control("later")
        let macro = try definition(other + [token(name), end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        var outer = macro
        outer.isOuter = true
        engine.assign(name, .macro(outer), global: false)
        try start(macro, in: engine)
        XCTAssertThrowsError(try skip(engine)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer"))
        }
        var forbidden = end
        forbidden.alignmentEnd = true
        for invalid in [forbidden, token(.loaderBoundary)] {
            let bad = try definition(other + [invalid, end], in: engine)
            XCTAssertNil(bad.conditionalEdges)
            try start(bad, in: engine)
            XCTAssertThrowsError(try skip(engine))
        }
    }

    func testBoundedDistanceAndDeadlineBeforeJump() throws {
        let engine = job()
        let macro = try definition(Array(repeating: other[0], count: EngineJob.cancellationInterval) + [end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), EngineJob.cancellationInterval + 1)
        try start(macro, in: engine)
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try engine.skipBranch(stopAtElse: true)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(engine.frames.last?.cursor, 0)
        let large = try definition(Array(repeating: other[0], count: EngineJob.cancellationInterval + 1) + [end], in: engine)
        for _ in 0..<2 {
            try start(large, in: engine)
            XCTAssertEqual(try skip(engine), EngineJob.cancellationInterval + 2)
        }
    }

    func testInheritedStateHasNoSharedJumpsAndGlobalWriteChecksEachSavedRole() throws {
        let engine = job()
        let alias = TeXSymbol.control("test")
        let macro = try definition(other + [token(alias), split, end], in: engine)
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 8)
        let child = job()
        child.inheritTeXState(from: engine)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 8)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 2)
        engine.saved.append(engine.state)
        engine.assign(alias, .alias(.control("fi")), global: false)
        // Warm another address so the saved state's original jump remains.
        let local = try definition(other + [token(alias), end], in: engine)
        try start(local, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        // Same local meaning, different saved meaning.
        engine.assign(alias, .alias(.control("fi")), global: true)
        engine.state = try XCTUnwrap(engine.saved.popLast())
        try start(macro, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        XCTAssertTrue(engine.conditions.isEmpty)
        try start(macro, in: child)
        XCTAssertEqual(try skip(child), 2)
        XCTAssertEqual(child.point, split.point)
    }

    func testOwnerUnwindsTheNestedScanBeforeReusingTheOuterTarget() throws {
        let engine = job()
        let macro = try definition(other + [token(.control("or")), end] + other + [split, end], in: engine)
        for cost in [15, 4] {
            try start(macro, in: engine)
            _ = try engine.beginCondition(type: 17)
            let before = engine.steps
            try engine.skipBranch(stopAtElse: true, owner: 0)
            XCTAssertEqual(engine.steps - before, cost)
            XCTAssertEqual(engine.conditions.count, 1)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(try engine.raw()?.symbol, end.symbol)
        }
    }

    func testTableLimitLeavesNewMacrosOnOrdinaryReaderAndRetainsExistingEntries() throws {
        let engine = job()
        let body = other + [split, end]
        let first = try definition(body, in: engine)
        try start(first, in: engine)
        XCTAssertEqual(try skip(engine), 7)
        for _ in 1..<8192 {
            try start(try definition(body, in: engine), in: engine)
            XCTAssertEqual(try skip(engine), 7)
        }
        let excess = try definition(body, in: engine)
        for _ in 0..<2 {
            try start(excess, in: engine)
            XCTAssertEqual(try skip(engine), 7)
        }
        try start(first, in: engine)
        XCTAssertEqual(try skip(engine), 2)
        XCTAssertEqual(engine.branchJumps.count, 8192)
    }
}
