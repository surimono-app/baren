import Foundation
import XCTest
@testable import BarenCore

final class BranchLiteralTests: XCTestCase {
    private func token(_ symbol: TeXSymbol, _ column: Int = 1) -> TeXToken {
        TeXToken(symbol: symbol, point: SourcePoint(file: "branch.tex", line: 3, column: column))
    }
    private func letters(_ n: Int) -> [TeXToken] {
        (0..<n).map { token(.character("a", 11), $0 + 1) }
    }
    private var marker: TeXToken { token(.character("#", 6)) }
    private var first: [TeXToken] { [marker, token(.character("1", 12))] }
    private var second: [TeXToken] { [marker, token(.character("2", 12))] }
    private var end: TeXToken { token(.control("fi"), 90) }
    private func job() -> EngineJob { EngineJob(project: .memory(["main.tex": .text("")])) }
    private func prepared(_ body: [TeXToken], _ arguments: [[TeXToken]] = []) throws -> EngineJob {
        let engine = job()
        var macro = TeXMacro(prefix: [], delimiters: arguments.map { _ in [] }, body: body, optionalFirst: nil)
        try macro.validateDefinition(in: engine)
        let input = arguments.flatMap { [token(.character("{", 1))] + $0 + [token(.character("}", 2))] }
        engine.frames = [TeXFrame(input)]
        try engine.macroCall(macro)
        _ = try engine.beginCondition(type: 0)
        return engine
    }

    private func index(_ body: [TeXToken]) throws -> [Int: Int]? {
        try job().validateBody(body, parameters: 9, indexLiterals: true).branches
    }

    func testLiteralOffsetsBeforeAndAfterArgumentsChargeOneStepPerJump() throws {
        let nested = [token(.control("iftrue")), token(.control("else")), end]
        let short = letters(5)
        let long = letters(80)
        let command = token(.control("relax"))
        let mixed = short + Array(repeating: command, count: 100) + letters(64)
        let ninth = [marker, token(.character("9", 12))]
        // Index coverage is independent of the number of reads when
        // the same characters are scanned without an index.
        let scenarios: [([TeXToken], [[TeXToken]], Bool, Bool, Int, Int, Int)] = [
            (mixed, [], false, false, 4 + 63, 103, 103),
            (short, [nested], false, false, 4, 2, 2),
            (long, [], false, false, 0, 2, 2),
            (short + first + short, [nested], true, false, 4 + 4, 6, 6),
            // The empty argument separates two proofs but no actual characters.
            (first + short + second + short + first, [nested, []], false, false, 4 + 4, 9, 8),
            (first + long + second + long + first, [[], nested], false, true, 0, 6, 6),
            ([marker, marker] + long + first + first + long, [nested], false, true, 0, 10, 10),
            ([marker, marker] + short, [], false, false, 4, 3, 3),
            (short + ninth + short, Array(repeating: [], count: 8) + [nested], true, false, 4 + 4, 6, 6)
        ]
        for (body, args, splice, segmented, saved, reads, flatReads) in scenarios {
            let fast = try prepared(body + [end, token(.control("tail"))], args)
            let frame = try XCTUnwrap(fast.frames.last)
            XCTAssertEqual(frame.borrowedTokens != nil, splice)
            XCTAssertEqual(frame.segmentedTokens != nil, segmented)
            // Fixed offsets remain exclusive to unsubstituted bodies.
            // A second table binds literal spans to this call's offsets.
            let substituted = body.contains { $0.symbol.category == 6 }
            XCTAssertEqual(frame.branchLiteralLengths != nil, !substituted && saved > 0)
            if substituted && saved > 0 {
                XCTAssertEqual(frame.verifiedGroups?.names.values.reduce(0) { $0 + $1.utf8.count - 1 }, saved)
            }
            let flat = job()
            flat.frames = [TeXFrame((0..<frame.tokenCount).map { frame.token(at: $0) })]
            _ = try flat.beginCondition(type: 0)
            let before = fast.steps
            for engine in [fast, flat] { engine.cancellationCheckAt = engine.steps + 3 }
            try fast.skipBranch(stopAtElse: true)
            try flat.skipBranch(stopAtElse: true)
            XCTAssertTrue(fast.conditions.isEmpty)
            XCTAssertEqual(fast.point, flat.point)
            XCTAssertEqual(frame.cursor, flat.frames.last?.cursor)
            XCTAssertEqual(fast.steps - before, reads)
            XCTAssertEqual(flat.steps, flatReads)
            XCTAssertEqual(fast.cancellationCheckAt - fast.steps, flat.cancellationCheckAt - flat.steps)
            XCTAssertEqual(try fast.raw()?.symbol, .control("tail"))
        }
    }

    func testReassignedAliasesAndArgumentsAreReadFromLiveState() throws {
        let run = letters(9)
        let split = token(.control("stopHere"), 25)
        for embedded in [false, true] {
            var body = run + (embedded ? first : [split])
            body += run + [end]
            let engine = try prepared(body, embedded ? [[split]] : [])
            engine.assign(.control("stopHere"), .alias(.control("else")), global: false)
            try engine.skipBranch(stopAtElse: true)
            XCTAssertEqual(engine.point, split.point)
            XCTAssertEqual(engine.conditions.count, 1)
            XCTAssertEqual(try engine.raw()?.symbol, .character("a", 11))
        }
    }

    func testRealDefinitionsKeepNestedConditionalsCaseBranchesAndParameterMarkers() throws {
        let source = #"""
        \def\pick#1#2{\ifcase#1 leftword\or abcd##efgh\or\typeout{PICK=#2}\else fallback\fi}
        \def\nested#1{\iffalse ignoredword#1morewords\else\typeout{NESTED}\fi}
        \pick{2}{yes}\nested{\iftrue innerword\else altword\fi}
        \let\saved\nested
        \def\nested#1{\iftrue\typeout{REDEFINED}\else textXXXX\fi}
        \saved{}\nested{}
        """#
        let output = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.messages, ["PICK=yes", "NESTED", "NESTED", "REDEFINED"])
    }

    func testDefinitionsIndexTheFinalValidatedBodyAndKeepBraceDelimiters() throws {
        let source = #"""
        \def\word{letters}
        \def\fixed{\iffalse letters\fi}
        \edef\local{\noexpand\iffalse\word\noexpand\fi}
        {\xdef\kept{\noexpand\iffalse\word\noexpand\fi}}
        \let\copy\fixed
        \gdef\fixed{\iffalse longerword\fi}
        \def\brace#{\iffalse unused\fi}
        \def\sub#1{\iffalse abcdef#1\fi}
        \def\hash{\iffalse abcdef##\fi}
        \copy\fixed\local\kept\brace{\typeout{BRACE}}
        """#
        let engine = EngineJob(project: try ProjectInputs(files: ["main.tex": source]))
        XCTAssertEqual(try engine.run("main.tex").messages, ["BRACE"])
        for (name, length) in [("copy", 7), ("fixed", 10), ("local", 7), ("kept", 7),
                               ("brace", 6), ("sub", 0), ("hash", 0)] {
            guard case .macro(let macro)? = engine.state.definitions[.control(name)] else {
                return XCTFail("Missing \(name)")
            }
            XCTAssertEqual(macro.branchLiterals, length == 0 ? nil : [1: length], name)
        }
    }

    func testConsumingAnUnusedArgumentDoesNotBypassScanningOrChangeExecutedWork() throws {
        let body = letters(9)
        let input = [token(.character("{", 1))] + letters(5) + [token(.character("}", 2))]
        let baseline = job()
        let indexed = job()
        var macro = TeXMacro(prefix: [], delimiters: [[]], body: body, optionalFirst: nil)
        baseline.frames = [TeXFrame(input)]
        indexed.frames = [TeXFrame(input)]
        try baseline.macroCall(macro)
        try macro.validateDefinition(in: indexed)
        try indexed.macroCall(macro)
        XCTAssertNotNil(indexed.frames.last?.branchLiteralLengths)
        for _ in 0...body.count {
            XCTAssertEqual(try indexed.raw()?.symbol, try baseline.raw()?.symbol)
        }
        XCTAssertEqual(indexed.steps, baseline.steps)
        XCTAssertEqual(indexed.expansion.allocated, baseline.expansion.allocated)
        indexed.frames = [TeXFrame([token(.control("par"))])]
        XCTAssertThrowsError(try indexed.macroCall(macro)) {
            XCTAssertTrue(String(describing: $0).contains("Paragraph ended"))
        }
    }

    func testMutationInvalidatesBothTheDefinitionAndTheInstalledProof() throws {
        var macro = TeXMacro(prefix: [], delimiters: [], body: letters(9) + [end], optionalFirst: nil)
        try macro.validateDefinition(in: job())
        let copy = macro
        try macro.editBody(in: job()) { $0[0] = end }
        XCTAssertNil(macro.branchLiterals)
        XCTAssertNotNil(copy.branchLiterals)
        let engine = job()
        try engine.macroCall(copy)
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertEqual(frame.branchLiteralLengths, [0: 9])
        frame.tokens = [end]
        XCTAssertNil(frame.branchLiteralLengths)
        _ = try engine.beginCondition(type: 0)
        try engine.skipBranch(stopAtElse: true)
        XCTAssertEqual(frame.cursor, 1)
    }

    func testSpecialTokensAreNeverCoveredByTheIndex() throws {
        var flagged = letters(5)
        flagged[0].alignmentEnd = true
        flagged[1].alignmentRead = 1
        flagged[2].protected = true
        flagged[3].frozenRelax = true
        flagged[4].spelling = .utf8Scalar
        let other = [token(.active("~")), token(.loaderBoundary), token(.control("ifx")),
                     token(.character("{", 1)), token(.character("}", 2)), token(.character("字", 11))]
        for value in flagged + other {
            XCTAssertEqual(try index(letters(6) + [value] + letters(8)), [0: 6, 7: 8])
        }
        let engine = try prepared(letters(6) + [flagged[0]] + letters(6) + [end])
        XCTAssertThrowsError(try engine.skipBranch(stopAtElse: true)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden alignment template end"))
        }
        XCTAssertEqual(engine.frames.last?.cursor, 7)
    }

    func testLateOuterControlAndLoaderEndStillFailDuringSkip() throws {
        let engine = try prepared(letters(8) + [token(.control("outerToken"))] + letters(8) + [end])
        engine.assign(.control("outerToken"), .macro(TeXMacro(prefix: [], delimiters: [],
            body: [], optionalFirst: nil, isOuter: true)), global: false)
        XCTAssertThrowsError(try engine.skipBranch(stopAtElse: true)) {
            XCTAssertTrue(String(describing: $0).contains("Forbidden outer control sequence"))
        }
        let boundary = try prepared(letters(8))
        boundary.frames.last?.endsOptionBody = true
        XCTAssertThrowsError(try boundary.skipBranch(stopAtElse: true)) {
            XCTAssertTrue(String(describing: $0).contains("at loader boundary"))
        }
        XCTAssertFalse(try XCTUnwrap(boundary.frames.last).endsOptionBody)
    }

    func testUnindexedLiteralRunsStopOnEachTopLevelOrAndIgnoreNestedOnes() throws {
        let engine = job()
        let branch = token(.control("or"), 27)
        let inner = token(.control("ifcase"), 19)
        let body = letters(5) + [inner] + letters(8) + [branch, end, branch]
        let tail = letters(11) + [branch, token(.control("tail")), end]
        engine.frames = [TeXFrame(body + tail)]
        _ = try engine.beginCondition(type: 16)
        engine.cancellationCheckAt = 2
        try engine.skipBranch(stopAtElse: true, branchesToSkip: 2)
        XCTAssertEqual(engine.steps, 8)
        XCTAssertEqual(engine.frames.last?.cursor, body.count + 12)
        XCTAssertEqual(engine.point, branch.point)
        XCTAssertEqual(engine.conditions.count, 1)
        XCTAssertEqual(try engine.raw()?.symbol, .control("tail"))
    }

    func testShortOversizeAndFragmentedBodiesUseBoundedReads() throws {
        for n in [3, 4, 64, 65, 67, 8000] {
            XCTAssertEqual(try index(letters(n)), (4...64).contains(n) ? [0: n] : nil)
        }
        let separator = token(.control("foo"))
        for n in [8192, 8193] {
            let body = letters(5) + [separator] + letters(n - 6)
            XCTAssertEqual(try index(body), n == 8192 ? [0: 5] : nil)
        }
        let run = letters(4) + [separator]
        for n in [63, 64, 65] {
            XCTAssertEqual(try index((0..<n).flatMap { _ in run })?.count, n <= 64 ? n : nil)
        }
        let body = (0..<65).flatMap { _ in run }
        let engine = try prepared(body + [end])
        let frame = try XCTUnwrap(engine.frames.last)
        XCTAssertNil(frame.branchLiteralLengths)
        XCTAssertEqual(frame.verifiedGroups?.names.count, 64)
        let start = engine.steps
        try engine.skipBranch(stopAtElse: true)
        // The separate name table retains the first 64 four-token runs.
        // The final unindexed run also costs one step. All 65
        // control sequences and the closing fi remain separate.
        XCTAssertEqual(engine.steps - start, 65 * 2 + 1)
    }

    func testBoundedJumpsKeepStepAndAllocationLimitsAndLastSourcePosition() throws {
        let engine = try prepared(letters(64) + [token(.control("relax"))] + letters(64) + [end])
        let allocations = engine.expansion.allocated
        engine.steps = EngineJob.baseStepLimit - 2
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try engine.skipBranch(stopAtElse: true)) {
            XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
        }
        XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
        XCTAssertEqual(engine.frames.last?.cursor, 64)
        XCTAssertEqual(engine.point.column, 64)
        XCTAssertEqual(engine.expansion.allocated, allocations)
        XCTAssertEqual(EngineJob.maximumStepLimit, 8_000_000)
    }

    func testSkipPreservesTheNextLiteralBatchBoundary() throws {
        // Text runs after a skipped branch must still start at the same
        // source columns. The ordinary reader stops at each 1024-step check.
        for length in [4, 9, 64] {
            let body = letters(length) + [end]
            for distance in [1, 2, length - 1, length, length + 1, length + 2, 70, 1024] {
                let fast = try prepared(body)
                let ordinary = job()
                // Disable unindexed batching in the reference list only.
                ordinary.frames = [TeXFrame(body.map { token in
                    var copy = token
                    if copy.indexableASCII != nil { copy.protected = true }
                    return copy
                })]
                _ = try ordinary.beginCondition(type: 0)
                for engine in [fast, ordinary] {
                    engine.cancellationCheckAt = engine.steps + distance
                    try engine.skipBranch(stopAtElse: true)
                }
                XCTAssertEqual(fast.cancellationCheckAt - fast.steps,
                               ordinary.cancellationCheckAt - ordinary.steps,
                               "length \(length), distance \(distance)")
                XCTAssertEqual(ordinary.steps - fast.steps, length - 1)
                XCTAssertEqual(fast.point, ordinary.point)
            }
        }
    }

    func testUnindexedReadersRetainThePreciseLimitAndInteriorCancellationPoint() async throws {
        for name in [false, true] {
            let engine = job()
            let body = letters(ExecutionSteps.pollInterval + 6)
            engine.frames = [TeXFrame(body + [name ? token(.control("endcsname")) : end])]
            if !name { _ = try engine.beginCondition(type: 0) }
            engine.steps = EngineJob.baseStepLimit - 4
            engine.cancellationCheckAt = Int.max
            XCTAssertThrowsError(try Self.scan(engine, name: name)) {
                XCTAssertTrue(String(describing: $0).contains("TeX execution limit exceeded"))
            }
            XCTAssertEqual(engine.steps, EngineJob.baseStepLimit)
            XCTAssertEqual(engine.point, body[2].point)
            XCTAssertEqual(engine.frames.last?.cursor, 3)
            XCTAssertEqual(engine.csNameDepth, 0)
            XCTAssertEqual(engine.restrictedScanDepth, 0)

            let task = Task.detached {
                let cancelled = EngineJob(project: .memory(["main.tex": .text("")]))
                cancelled.frames = [TeXFrame(body)]
                if !name { _ = try cancelled.beginCondition(type: 0) }
                cancelled.cancellationCheckAt = 4
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    try Self.scan(cancelled, name: name)
                    XCTFail("Cancelled literal scan completed")
                } catch is CancellationError {
                    XCTAssertEqual(cancelled.steps, 4)
                    XCTAssertEqual(cancelled.point, body[2].point)
                    XCTAssertEqual(cancelled.frames.last?.cursor, 3)
                    XCTAssertEqual(cancelled.csNameDepth, 0)
                    XCTAssertEqual(cancelled.restrictedScanDepth, 0)
                }
            }
            try await task.value
        }
    }

    private static func scan(_ engine: EngineJob, name: Bool) throws {
        if name { _ = try engine.scanControlName(deferBranchAt: nil) }
        else { try engine.skipBranch(stopAtElse: true) }
    }

    func testDeadlineIsCheckedBeforeTakingAJump() throws {
        let engine = try prepared(letters(64) + [end])
        engine.cancellationCheckAt = Int.max
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            Thread.sleep(forTimeInterval: 0.015)
            try engine.skipBranch(stopAtElse: true)
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertEqual(engine.frames.last?.cursor, 0)
    }

    func testCancellationIsCheckedBeforeTakingAJump() async throws {
        let task = Task.detached {
            let job = EngineJob(project: .memory(["main.tex": .text("")]))
            let p = SourcePoint(file: "macro.tex", line: 1, column: 1)
            let text = Array(repeating: TeXToken(symbol: .character("x", 11), point: p), count: 32)
            var macro = TeXMacro(prefix: [], delimiters: [], body: text, optionalFirst: nil)
            try macro.validateDefinition(in: job)
            try job.macroCall(macro)
            _ = try job.beginCondition(type: 0)
            job.cancellationCheckAt = Int.max
            withUnsafeCurrentTask { $0?.cancel() }
            do { try job.skipBranch(stopAtElse: true); XCTFail("Cancelled branch completed") }
            catch is CancellationError { XCTAssertEqual(job.frames.last?.cursor, 0) }
        }
        try await task.value
    }
}
