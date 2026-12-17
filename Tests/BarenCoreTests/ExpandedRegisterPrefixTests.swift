import XCTest
@testable import BarenCore

final class ExpandedRegisterPrefixTests: XCTestCase {
    private let one = #"\expandafter{\the\A"#
    private let two = #"\expandafter\expandafter\expandafter{\expandafter\the\expandafter\A\the\B"#

    private func job(_ program: String, a: String = #"{a}\unexpandedName#"#,
                     b: String = #"\par{b}"#, tail: String = #"{tail}\the\A"#) throws -> EngineJob {
        let setup = #"\toksdef\A=231\toksdef\B=232\A={"# + a + #"}\B={"# + b
            + #"}\def\transfer{="# + program + tail + #"}\done}\bye"#
        let job = EngineJob(project: .memory(["setup.tex": .text(setup)]))
        _ = try job.run("setup.tex")
        guard case .macro(let macro)? = job.getMeaning(job.controlToken("transfer")) else {
            throw BarenError("Missing transfer macro")
        }
        job.frames.removeAll()
        try job.macroCall(macro)
        return job
    }

    private func identity(_ job: EngineJob, _ register: Int) -> [String] {
        (job.state.tokenLists[register] ?? []).map {
            "\($0.symbol)|\($0.point)|\($0.protected)|\($0.frozenRelax)|\($0.spelling)|\($0.alignmentEnd)|\($0.alignmentRead)"
        }
    }

    func testNumberedTargetAndSelfAssignmentThroughExecution() throws {
        let source = #"""
        \toksdef\A=231 \toksdef\B=232
        \A={A}\B={B}
        \def\join{\toks233=\expandafter\expandafter\expandafter{\expandafter\the\expandafter\A\the\B C}}
        \def\append{\A=\expandafter{\the\A D}}
        \join\append\typeout{lists:\the\toks233/\the\A/\the\B}
        \bye
        """#
        let engine = EngineJob(project: .memory(["main.tex": .text(source)]))
        XCTAssertEqual(try engine.run("main.tex").messages, ["lists:ABC/AD/B"])
    }

    func testSameOrderAndFlagsAsOrdinaryExpansionForAliasedRegisters() throws {
        for program in [one, two] {
            for target in [231, 232, 233] {
                let fast = try job(program), normal = try job(program)
                normal.afterAssignmentToken = normal.controlToken("defer")
                let a = fast.expansion.allocated, b = normal.expansion.allocated
                let x = fast.steps, y = normal.steps
                try fast.assignTokenList(target, global: false)
                try normal.assignTokenList(target, global: false)
                XCTAssertEqual(fast.expansion.allocated - a, normal.expansion.allocated - b)
                XCTAssertLessThan(fast.steps - x, normal.steps - y)
                XCTAssertEqual(identity(fast, target), identity(normal, target))
                XCTAssertEqual(try fast.take("tail").symbol, .control("done"))
                XCTAssertEqual(try normal.take("tail").symbol, .control("done"))
            }
        }
    }

    func testEmptyListsAndUnexpandedTail() throws {
        for (a, b) in [("", ""), ("", "b"), ("{a}", ""), ("{a}", "b")] {
            let fast = try job(two, a: a, b: b)
            let normal = try job(two, a: a, b: b)
            normal.afterAssignmentToken = normal.controlToken("hook")
            try fast.assignTokenList(231, global: false)
            try normal.assignTokenList(231, global: false)
            XCTAssertEqual(identity(fast, 231), identity(normal, 231))
            XCTAssertEqual(fast.state.tokenLists[231]?.suffix(2).map(\.symbol), [.control("the"), .control("A")])
        }
    }

    func testNoSpeculativeReadsAcrossBoundariesOrModifiedMeanings() throws {
        for scenario in ["expansion", "the", "right", "token", "hook", "nesting", "align",
                         "head", "register", "large", "poll", "budget", "short"] {
            let engine = try job(two, a: scenario == "large" ? String(repeating: "A", count: 1_025) : "A")
            try engine.scanOptionalEquals()
            let original = try XCTUnwrap(engine.frames.last)
            switch scenario {
            case "expansion": engine.assign(.control("expandafter"), .undefined, global: false)
            case "the": engine.assign(.control("the"), .undefined, global: false)
            case "right": engine.assign(.control("B"), .undefined, global: false)
            case "register": engine.assign(.control("A"), .tokenRegister(-1), global: false)
            case "hook": engine.afterAssignmentToken = engine.controlToken("after")
            case "nesting": engine.expansionDepth = 64
            case "align": engine.tabularCellDepth = 1
            case "head": engine.isPackingRunningHead = true
            case "token":
                var copy = (1..<original.tokenCount).map { original.token(at: $0) }
                copy[8].protected = true
                engine.frames = [TeXFrame(copy)]
            case "short": engine.frames = [TeXFrame((1..<11).map { original.token(at: $0) })]
            case "poll": engine.cancellationCheckAt = engine.steps + 8
            case "budget": engine.expansion = .init(allocated: 5_000_000)
            default: break
            }
            let frame = try XCTUnwrap(engine.frames.last)
            let position = frame.cursor, steps = engine.steps, allocated = engine.expansion.allocated
            XCTAssertNil(try engine.expandedRegisterPrefix(), scenario)
            XCTAssertEqual(frame.cursor, position)
            XCTAssertEqual(engine.steps, steps)
            XCTAssertEqual(engine.expansion.allocated, allocated)
        }
    }

    func testOrdinaryLimitsAndMissingTailNeverInstallAPartialAssignment() throws {
        for cause in ["work", "allocation", "missing"] {
            let engine = try job(two)
            let before = identity(engine, 231)
            if cause == "work" { engine.steps = EngineJob.baseStepLimit - 3 }
            if cause == "allocation" { engine.expansion = .init(allocated: 4_999_999) }
            if cause == "missing" {
                let frame = try XCTUnwrap(engine.frames.last)
                engine.frames = [TeXFrame((0..<12).map { frame.token(at: $0) })]
            }
            XCTAssertThrowsError(try engine.assignTokenList(231, global: false))
            XCTAssertEqual(identity(engine, 231), before)
        }
    }
}
