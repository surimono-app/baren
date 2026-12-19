import Foundation
import XCTest
@testable import BarenCore

final class TokenListDefinitionTests: XCTestCase {
    private func prepared(_ call: String = #"A{B}#1\Stop ignored\relax\result"#,
                          extra: String = "") throws -> EngineJob {
        let setup = #"\toksdef\storage=231\long\def\transfer#1\Stop#2\relax#3{\storage{#1}\edef#3{\the\storage}}\def\result{old}"#
            + extra + #"\bye"#
        let job = EngineJob(project: .memory(["setup.tex": .text(setup)]))
        _ = try job.run("setup.tex")
        job.frames = [TeXFrame(TeXReader(file: "call.tex", text: call), restoreAt: nil)]
        return job
    }

    private func macro(_ job: EngineJob) throws -> TeXMacro {
        guard case .macro(let value)? = job.getMeaning(job.controlToken("transfer")) else {
            throw NSError(domain: "missing test macro", code: 1)
        }
        return value
    }

    private func drainOrdinary(_ job: EngineJob) throws {
        while let token = try job.raw() {
            if try !job.expandOne(token) { try job.execute(token) }
        }
    }

    func testTransferPreservesQuotedParametersSourcePointsAndRegisterContents() throws {
        let fused = try prepared(), original = try prepared()
        XCTAssertTrue(try fused.executeTokenListDefinition(fused.controlToken("transfer"), macro: macro(fused)))
        try original.macroCall(macro(original))
        try drainOrdinary(original)
        XCTAssertEqual(try fused.meaning(of: fused.controlToken("result")),
                       try original.meaning(of: original.controlToken("result")))
        let actual = try XCTUnwrap(fused.state.tokenLists[231])
        let expected = try XCTUnwrap(original.state.tokenLists[231])
        XCTAssertEqual(actual.map(\.symbol), expected.map(\.symbol))
        XCTAssertEqual(actual.map(\.point), expected.map(\.point))
        guard case .macro(let actualMacro)? = fused.getMeaning(fused.controlToken("result")),
              case .macro(let expectedMacro)? = original.getMeaning(original.controlToken("result")) else {
            return XCTFail("Both paths must define the result")
        }
        XCTAssertEqual(actualMacro.body.map(\.symbol), expectedMacro.body.map(\.symbol))
        XCTAssertEqual(actualMacro.body.map(\.point), expectedMacro.body.map(\.point))
        XCTAssertEqual(fused.point, original.point)
    }

    func testFusedDefinitionHasTheSameVerifiedNameAsAnOrdinaryEdef() throws {
        for text in ["x", "xy", "abc", "longername", String(repeating: "p", count: 64),
                     String(repeating: "q", count: 65)] {
            let call = text + #"\Stop ignored\relax\result"#
            let fused = try prepared(call), original = try prepared(call)
            XCTAssertTrue(try fused.executeTokenListDefinition(fused.controlToken("transfer"), macro: macro(fused)))
            try original.macroCall(macro(original))
            try drainOrdinary(original)
            for job in [fused, original] {
                guard case .macro(let result)? = job.getMeaning(job.controlToken("result")) else {
                    return XCTFail("Missing token list definition")
                }
                job.frames = [TeXFrame([job.controlToken("endcsname")])]
                try job.macroCall(result)
                let indexed = (2...64).contains(text.count)
                XCTAssertEqual(job.frames.last?.literalName, indexed ? text : nil)
                let before = job.steps
                XCTAssertEqual(try job.scanControlName(deferBranchAt: nil).symbol, .control(text))
                // One name run, the exhausted list, then the caller's terminator.
                XCTAssertEqual(job.steps - before, 3)
            }
        }
    }

    func testExpansionOnlyCallLeavesBothAssignmentsPending() throws {
        let job = try prepared()
        XCTAssertTrue(try job.expandOne(job.controlToken("transfer")))
        XCTAssertNil(job.state.tokenLists[231])
        XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->old")
        XCTAssertEqual(try job.raw()?.symbol, .control("storage"))
    }

    func testLivePrimitiveAndObservableContextsFallBackWithoutConsumingInput() throws {
        for scenario in ["the", "edef", "hook", "globaldefs", "prefix", "alignment", "outer", "packing", "frame-limit"] {
            let job = try prepared()
            switch scenario {
            case "the", "edef": job.assign(.control(scenario), .macro(TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil)), global: false)
            case "hook": job.afterAssignmentToken = job.controlToken("relax")
            case "globaldefs": job.state.globalDefinitions = -1
            case "prefix": job.assignmentPrefixes.insert(.global)
            case "alignment": job.tabularCellDepth = 0
            case "outer": job.assign(.control("Outer"), .macro(TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)), global: false)
            case "packing": job.isPackingStandardOutputLayer = true
            default: job.frames += Array(repeating: TeXFrame([]), count: 505)
            }
            XCTAssertFalse(try job.executeTokenListDefinition(job.controlToken("transfer"), macro: macro(job)), scenario)
            XCTAssertNil(job.state.tokenLists[231], scenario)
            XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->old", scenario)
        }
    }

    func testBulkMaterializationStillConsumesAllocationBudget() throws {
        let job = try prepared()
        job.expansion = .init(allocated: 5_000_000)
        XCTAssertThrowsError(try job.executeTokenListDefinition(job.controlToken("transfer"), macro: macro(job))) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertNil(job.state.tokenLists[231])
        XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->old")
    }

    func testInvalidTargetKeepsTheOriginalAssignmentThenDiagnostic() throws {
        let fused = try prepared(#"A\Stop ignored\relax x"#)
        let original = try prepared(#"A\Stop ignored\relax x"#)
        XCTAssertTrue(try fused.executeTokenListDefinition(fused.controlToken("transfer"), macro: macro(fused)))
        try original.macroCall(macro(original))
        var errors: [String] = []
        for job in [fused, original] {
            do { try drainOrdinary(job); XCTFail("Expected an invalid definition target") }
            catch { errors.append(String(describing: error)) }
        }
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(errors.first, errors.last)
        XCTAssertEqual(fused.state.tokenLists[231]?.map(\.symbol), original.state.tokenLists[231]?.map(\.symbol))
    }

    func testLongPayloadAvoidsTheGeneratedBalancedGroupReplay() throws {
        let batch = EngineJob.cancellationInterval
        for count in [batch, batch + 1, 8_000] {
            let call = String(repeating: "x", count: count) + #"\Stop ignored\relax\result"#
            let fused = try prepared(call), original = try prepared(call)
            let initialFused = fused.steps, initialOriginal = original.steps
            XCTAssertTrue(try fused.executeTokenListDefinition(fused.controlToken("transfer"), macro: macro(fused)))
            try original.macroCall(macro(original)); try drainOrdinary(original)
            XCTAssertEqual(try fused.meaning(of: fused.controlToken("result")),
                           try original.meaning(of: original.controlToken("result")))
            // Only the ordinary path copies the balanced argument in batches.
            // Its fixed overhead includes one paired read for the \edef target and brace.
            let copies = (count + batch - 1) / batch
            let saved = (original.steps - initialOriginal) - (fused.steps - initialFused)
            XCTAssertEqual(saved, 10 + copies, "payload: \(count)")
        }
    }
}
