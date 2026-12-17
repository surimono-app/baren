import XCTest
@testable import BarenCore

final class LookaheadProgramTests: XCTestCase {
    private let selector = #"""
        \def\route{\ifx\probe\firstkind\let\action\one\else
          \ifx\probe\otherkind\let\action\two\else\let\action\three\fi\fi\action}
        \def\firstkind{A}\def\otherkind{B}
        \def\one{\typeout{ONE-\the\currentiflevel}}
        \def\two{\typeout{TWO-\the\currentiflevel}}
        \def\three{\typeout{THREE-\the\currentiflevel}}
        """#

    private func run(_ source: String) throws -> (EngineJob, [String]) {
        let job = EngineJob(project: .memory(["test.tex": .text(source + #"\bye"#)]))
        let result = try job.run("test.tex")
        job.frames = []
        return (job, result.messages)
    }

    private func macro(_ job: EngineJob, _ name: String) throws -> TeXMacro {
        guard case .macro(let definition)? = job.getMeaning(job.controlToken(name)) else {
            throw BarenError("Expected macro " + name)
        }
        return definition
    }

    func testFutureletReusesOnlyTwoReadsInTheSameLiveReplacement() throws {
        for split in [false, true] {
            let (job, _) = try run(#"\def\continuation{}\def\source{B}"#)
            let first = job.controlToken("continuation"), lookahead = job.controlToken("source")
            let tail = job.controlToken("tail")
            let target = job.controlToken("probe")
            let frame = TeXFrame(split ? [lookahead, tail] : [target, first, lookahead, tail])
            job.frames = [frame]
            if split { job.frames.append(TeXFrame([target, first])) }
            let before = job.expansion.allocated
            try job.execute(job.controlToken("futurelet"))
            XCTAssertEqual(frame.cursor, 1)
            XCTAssertEqual(job.frames.last === frame, !split)
            XCTAssertEqual(job.expansion.allocated - before, split ? 2 : 0)
            XCTAssertTrue(job.sameMeaning(target, lookahead))
            job.assign(lookahead.symbol, .undefined, global: false)
            XCTAssertFalse(job.sameMeaning(target, lookahead))
            for token in [first, lookahead, tail] {
                XCTAssertEqual(try job.take("replay").symbol, token.symbol)
            }
        }
    }

    func testFutureletInsideAConditionalReplaysTheSameTokensAsFileInput() throws {
        let setup = #"""
        \def\mark{\typeout{marker}}
        \def\check{\ifx\next\mark\typeout{matched}\else\typeout{missed}\fi}
        """#
        let body = #"\iftrue\futurelet\next\check\mark\else\typeout{wrong}\fi"#
        let direct = try run(setup + body + body).1
        let wrapped = try run(setup + #"\def\probe{"# + body + #"}\probe\probe"#).1
        XCTAssertEqual(direct, ["matched", "marker", "matched", "marker"])
        XCTAssertEqual(wrapped, direct)
    }

    func testFutureletKeepsEndOfReplacementAndStackGuards() throws {
        let (job, _) = try run("")
        let head = ["probe", "next", "source"].map { job.controlToken($0) }
        let original = TeXFrame(head)
        job.frames = [original]
        try job.execute(job.controlToken("futurelet"))
        XCTAssertEqual(job.frames.count, 1)
        XCTAssertFalse(job.frames.last === original)
        XCTAssertEqual(try job.take("continuation").symbol, head[1].symbol)

        let live = TeXFrame(head + [job.controlToken("tail")])
        job.frames = (0..<511).map { _ in TeXFrame([]) } + [live]
        XCTAssertThrowsError(try job.execute(job.controlToken("futurelet"))) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(live.cursor, 3)
        job.frames = [live]
        live.cursor = 0
        job.expansion = .init(allocated: 4_999_999)
        XCTAssertThrowsError(try job.execute(job.controlToken("futurelet"))) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
    }

    func testSelectedAssignmentKeepsTheLiveTestAndTheCallerLevel() throws {
        let (_, messages) = try run(selector + #"""
            \let\probe\firstkind\route
            \iftrue{\let\probe\otherkind\route
            \def\two{\typeout{LOCAL}}\route}\route\fi
            \def\probe{D}\route
            \let\saved\route\def\route{X}\let\probe\otherkind\saved
            """#)
        XCTAssertEqual(messages, ["ONE-0", "TWO-1", "LOCAL", "ONE-1", "THREE-0", "TWO-0"])
    }

    func testOnlyTheSelectedOriginalTokensAreShared() throws {
        for (probe, offset) in [("firstkind", 3), ("otherkind", 10), ("missing", 14)] {
            let (job, _) = try run(selector + #"\let\probe\"# + probe)
            let original = try macro(job, "route")
            let start = job.expansion.allocated
            XCTAssertTrue(try job.expandOne(job.controlToken("route"), ordinaryExecution: true))
            let frame = try XCTUnwrap(job.frames.last)
            XCTAssertLessThan(frame.tokenCount, original.body.count)
            for i in [offset, offset + 1, offset + 2, 19] {
                let token = try job.take("action")
                XCTAssertEqual(token.symbol, original.body[i].symbol)
                XCTAssertEqual(token.point, original.body[i].point)
            }
            XCTAssertEqual(frame.cursor, frame.tokenCount)
            XCTAssertEqual(start, job.expansion.allocated)
        }
    }

    func testConditionalAliasesAndObservableReadersKeepTheWholeProgram() throws {
        func ordinary(_ edit: (EngineJob) throws -> Void, execute: Bool = true) throws {
            let (job, _) = try run(selector)
            try edit(job)
            let body = try macro(job, "route").body
            XCTAssertTrue(try job.expandOne(job.controlToken("route"), ordinaryExecution: execute))
            XCTAssertEqual(job.frames.last?.tokenCount, body.count)
            XCTAssertEqual(try job.take("ifx").symbol, .control("ifx"))
        }
        for name in ["iftrue", "else", "or", "fi"] {
            for target in ["probe", "firstkind", "otherkind", "action", "one", "two", "three"] {
                try ordinary { $0.assign(.control(target), .alias(.control(name)), global: false) }
            }
        }
        for name in ["ifx", "let", "else", "fi"] {
            try ordinary { $0.assign(.control(name), .alias(.control("relax")), global: false) }
        }
        try ordinary({ _ in }, execute: false)
        try ordinary { $0.assignmentPrefixes.insert(.global) }
        try ordinary { $0.afterAssignmentToken = $0.controlToken("hook") }
        try ordinary { $0.restrictedScanDepth = 1 }
        try ordinary { $0.tracksColumnShipouts = true }
        try ordinary { $0.tabularCellDepth = 1 }
        try ordinary { job in
            var outer = try macro(job, "two")
            outer.isOuter = true
            job.assign(.control("other"), .macro(outer), global: false)
        }
        try ordinary { job in
            job.conditions = [EngineJob.ConditionalFrame(type: 13)]
        }
        try ordinary { job in
            job.conditions = Array(repeating: EngineJob.ConditionalFrame(type: 13, branch: .thenBranch),
                                   count: 511)
        }
        let (job, _) = try run(selector)
        job.conditions = Array(repeating: EngineJob.ConditionalFrame(type: 13, branch: .thenBranch),
                               count: 510)
        XCTAssertTrue(try job.expandOne(job.controlToken("route"), ordinaryExecution: true))
        XCTAssertEqual(try job.take("selection").symbol, .control("let"))
    }

    func testSelectionKeepsPollDistanceAcrossBothSkips() throws {
        func read(_ probe: String, optimized: Bool, untilPoll: Int) throws -> (steps: Int, distance: Int) {
            let (job, _) = try run(selector + #"\let\probe\"# + probe)
            let before = job.steps
            job.cancellationCheckAt = before + untilPoll
            XCTAssertTrue(try job.expandOne(job.controlToken("route"), ordinaryExecution: optimized))
            while true {
                let token = try job.take("next instruction", ordinaryExecution: true)
                if token.symbol == .control("action") { break }
                if try !job.expandOne(token, ordinaryExecution: true) { try job.execute(token) }
            }
            XCTAssertTrue(job.conditions.isEmpty)
            return (job.steps - before, job.cancellationCheckAt - job.steps)
        }
        for probe in ["firstkind", "otherkind", "missing"] {
            for distance in 1...21 {
                let slow = try read(probe, optimized: false, untilPoll: distance)
                let fast = try read(probe, optimized: true, untilPoll: distance)
                XCTAssertEqual(fast.distance, slow.distance, "\(probe) at \(distance)")
                XCTAssertLessThan(fast.steps, slow.steps)
            }
        }
    }

    func testAfterAssignmentStillSeesTheSelectedBranch() throws {
        let (_, messages) = try run(selector + #"""
            \def\hook{\typeout{HOOK-\the\currentiflevel}}
            \let\probe\otherkind\afterassignment\hook\route
            \let\probe\firstkind\afterassignment\hook\route
            """#)
        XCTAssertEqual(messages, ["HOOK-2", "TWO-0", "HOOK-1", "ONE-0"])
    }

    func testEditDestroysProofEvenIfTheShapeIsAlmostTheSame() throws {
        let (job, _) = try run(selector)
        var route = try macro(job, "route")
        XCTAssertNotNil(route.lookahead)
        try route.editBody(in: job) { $0[15].symbol = .control("different") }
        XCTAssertNil(route.lookahead)
        try route.validateDefinition(in: job)
        XCTAssertNil(route.lookahead)
        var flags = try macro(job, "route")
        try flags.editBody(in: job) { $0[19].frozenRelax = true }
        try flags.validateDefinition(in: job)
        XCTAssertNil(flags.lookahead)
    }

    private let prepare = #"""
        \long\def\peek#1#2#3{\let\key=#1\def\yes{#2}\def\no{#3}\futurelet\actual\check}
        \def\check{\ifx\key\actual\expandafter\yes\else\expandafter\no\fi}
        """#

    private func prepared(_ args: String) throws -> EngineJob {
        let (job, _) = try run(prepare)
        job.preamble = true
        job.frames = [TeXFrame(TeXReader(file: "call.tex", text: args), restoreAt: nil)]
        return job
    }

    func testPreparedDefinitionsShareInputButLeaveFutureletToTheReader() throws {
        let job = try prepared(#"[{\abc{X}}{Y}["#)
        let start = job.expansion.allocated
        XCTAssertTrue(try job.expandOne(job.controlToken("peek"), ordinaryExecution: true))
        XCTAssertEqual(job.expansion.allocated, start)
        XCTAssertEqual(job.frames.last?.tokenCount, 3)
        XCTAssertEqual(try job.take("lookahead").symbol, .control("futurelet"))
        XCTAssertEqual(try macro(job, "yes").body.map(\.symbol), [
            .control("abc"), .character("{", 1), .character("X", 11), .character("}", 2)])
        XCTAssertEqual(try macro(job, "yes").body[0].point.file, "call.tex")
        XCTAssertEqual(try macro(job, "no").body[0].symbol, .character("Y", 11))
        XCTAssertNil(job.getMeaning(job.controlToken("actual")))
        XCTAssertTrue(job.sameMeaning(job.controlToken("key"),
            TeXToken(symbol: .character("[", 12), point: job.point)))
    }

    func testPreparationStaysOrdinaryWhenTheAssignmentCouldBeObserved() throws {
        func ordinary(_ args: String = "[{Y}{N}Z", _ edit: (EngineJob) -> Void = { _ in }) throws {
            let job = try prepared(args)
            edit(job)
            XCTAssertTrue(try job.expandOne(job.controlToken("peek"), ordinaryExecution: true))
            XCTAssertEqual(try job.take("let").symbol, .control("let"))
        }
        for args in ["{}{Y}{N}Z", "{ }{Y}{N}Z", "{xx}{Y}{N}Z", "[{#1}{N}Z", "[{Y}{##}Z",
                     "[{" + String(repeating: "Y", count: 257) + "}{N}Z"] {
            try ordinary(args)
        }
        try ordinary { $0.preamble = false }
        try ordinary { $0.afterAssignmentToken = $0.controlToken("hook") }
        try ordinary { $0.state.globalDefinitions = 1 }
        for name in ["let", "def", "futurelet"] {
            try ordinary { $0.assign(.control(name), .alias(.control("relax")), global: false) }
        }
    }

    func testChoiceAssignmentsHaveOrdinaryLocalScopeAndCanBeEmpty() throws {
        let (job, _) = try run(prepare + #"\def\yes{before}"#)
        job.preamble = true
        job.beginGroup(.simple, semi: false)
        job.frames = [TeXFrame(TeXReader(file: "call.tex", text: "[{}{}X"), restoreAt: nil)]
        XCTAssertTrue(try job.expandOne(job.controlToken("peek"), ordinaryExecution: true))
        XCTAssertTrue(try macro(job, "yes").body.isEmpty)
        XCTAssertTrue(try macro(job, "no").body.isEmpty)
        try job.endGroup(semi: false)
        XCTAssertEqual(try macro(job, "yes").body.compactMap(\.symbol.literal).joined(), "before")
        XCTAssertNil(job.getMeaning(job.controlToken("no")))
    }

    func testPreparationPreservesTheOrdinaryPollDistance() throws {
        func read(_ args: String, usingPreparation: Bool, untilPoll: Int) throws -> (steps: Int, distance: Int) {
            let job = try prepared(args)
            job.preamble = usingPreparation
            let before = job.steps
            job.cancellationCheckAt = before + untilPoll
            XCTAssertTrue(try job.expandOne(job.controlToken("peek"), ordinaryExecution: true))
            while true {
                let token = try job.take("next assignment", ordinaryExecution: true)
                if token.symbol == .control("futurelet") { break }
                try job.execute(token)
            }
            return (job.steps - before, job.cancellationCheckAt - job.steps)
        }
        for count in [0, 1, 2, 10, 256] {
            let payload = String(repeating: "p", count: count)
            let args = "[{" + payload + "}{" + payload + "}X"
            // Sweep every poll boundary in the setup, including both closing braces.
            for offset in 5...21 {
                let ordinary = try read(args, usingPreparation: false, untilPoll: count * 2 + offset)
                let fast = try read(args, usingPreparation: true, untilPoll: count * 2 + offset)
                XCTAssertEqual(ordinary.distance, fast.distance, "\(count) tokens and offset \(offset)")
                XCTAssertLessThan(fast.steps, ordinary.steps)
            }
        }
    }

    func testSetupCannotShadowTheNextDefinitionOrEnablePageActions() throws {
        for name in ["def", "let", "futurelet", "thepage", "@texttop"] {
            let source = #"\makeatletter"# + prepare.replacingOccurrences(of: #"\def\yes"#,
                with: #"\def\"# + name)
            let (job, _) = try run(source)
            XCTAssertNil(try macro(job, "peek").lookahead)
        }
    }
}
