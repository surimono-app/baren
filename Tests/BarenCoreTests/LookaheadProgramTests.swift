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
            let start = job.allocated
            XCTAssertTrue(try job.expandOne(job.controlToken("route"), ordinaryExecution: true))
            let frame = try XCTUnwrap(job.frames.last)
            XCTAssertLessThan(frame.tokenCount, original.body.count)
            for i in [offset, offset + 1, offset + 2, 19] {
                let token = try job.take("action")
                XCTAssertEqual(token.symbol, original.body[i].symbol)
                XCTAssertEqual(token.point, original.body[i].point)
            }
            XCTAssertEqual(frame.cursor, frame.tokenCount)
            XCTAssertEqual(start, job.allocated)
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
        try ordinary { $0.globalNext = true }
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
}
