import Foundation
import XCTest
@testable import BarenCore

final class TokenRegisterAssignmentTests: XCTestCase {
    private func prepared(_ call: String = #"A{B}#1\Stop{tail}"#,
                          extra: String = "") throws -> EngineJob {
        let setup = #"\toksdef\storage=232\storage{old}\def\result{before}\long\def\store#1\Stop#2{\storage{#1}\def\result{#2}\message{Stored}}"#
            + extra + #"\bye"#
        let job = EngineJob(project: .memory(["setup.tex": .text(setup)]))
        _ = try job.run("setup.tex")
        job.frames = [TeXFrame(TeXReader(file: "call.tex", text: call), restoreAt: nil)]
        return job
    }

    private func macro(_ job: EngineJob) throws -> TeXMacro {
        guard case .macro(let macro)? = job.getMeaning(job.controlToken("store")) else {
            throw NSError(domain: "missing store test macro", code: 1)
        }
        return macro
    }

    private func drainOrdinary(_ job: EngineJob) throws {
        while let token = try job.raw() {
            if try !job.expandOne(token) { try job.execute(token) }
        }
    }

    private func identity(_ tokens: [TeXToken]) -> [String] {
        tokens.map { token in
            String(describing: token.symbol) + "|" + String(describing: token.point)
                + "|\(token.protected)|\(token.frozenRelax)|\(token.alignmentEnd)|\(token.alignmentRead)|\(token.spelling)"
        }
    }

    func testStoresLiteralArgumentAndExecutesTheOriginalContinuation() throws {
        let fused = try prepared(), original = try prepared()
        XCTAssertTrue(try fused.executeTokenRegisterAssignment(fused.controlToken("store"), macro: macro(fused)))
        try original.macroCall(macro(original))
        try drainOrdinary(fused); try drainOrdinary(original)
        XCTAssertEqual(identity(fused.state.tokenLists[232] ?? []), identity(original.state.tokenLists[232] ?? []))
        XCTAssertEqual(try fused.meaning(of: fused.controlToken("result")), try original.meaning(of: original.controlToken("result")))
        XCTAssertEqual(fused.messages, original.messages)
        XCTAssertEqual(fused.point, original.point)
    }

    func testEmptyValueAndFollowingLiteralParameterKeepTheirMeaning() throws {
        let fused = try prepared(#"\Stop{##1}"#), original = try prepared(#"\Stop{##1}"#)
        XCTAssertTrue(try fused.executeTokenRegisterAssignment(fused.controlToken("store"), macro: macro(fused)))
        try original.macroCall(macro(original))
        try drainOrdinary(fused); try drainOrdinary(original)
        XCTAssertEqual(identity(fused.state.tokenLists[232] ?? []), identity(original.state.tokenLists[232] ?? []))
        XCTAssertEqual(try fused.meaning(of: fused.controlToken("result")), try original.meaning(of: original.controlToken("result")))
    }

    func testOriginalWholeInvocationLimitPrecedesAnyAssignment() throws {
        let call = String(repeating: "x", count: 249_990) + #"\Stop{"# + String(repeating: "y", count: 20) + "}"
        let fused = try prepared(call), original = try prepared(call)
        var errors: [String] = []
        for (job, optimized) in [(fused, true), (original, false)] {
            do {
                if optimized { _ = try job.executeTokenRegisterAssignment(job.controlToken("store"), macro: macro(job)) }
                else { try job.macroCall(macro(job)) }
                XCTFail("The original replacement is too large before the leading assignment")
            } catch { errors.append(String(describing: error)) }
            XCTAssertEqual(job.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old")
            XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->before")
        }
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(errors.first, errors.last)
        XCTAssertTrue(errors.first?.contains("Macro invocation is too large") == true)
    }

    func testLongLiteralSuffixRetainsTheOriginalInsertionPointBound() throws {
        let call = String(repeating: "x", count: 249_990) + #"\Stop{unused}"#
        let definition = #"\long\def\store#1\Stop#2{\storage{#1}"# + String(repeating: "y", count: 20) + "}"
        let fused = try prepared(call, extra: definition), original = try prepared(call, extra: definition)
        XCTAssertTrue(try fused.executeTokenRegisterAssignment(fused.controlToken("store"), macro: macro(fused)))
        try original.macroCall(macro(original))
        // The ordinary single-splice replacement checks its insertion point,
        // not the literal suffix. Falling back must preserve this acceptance.
        XCTAssertGreaterThan(try XCTUnwrap(original.frames.last).tokenCount, 250_000)
        XCTAssertEqual(fused.frames.last?.tokenCount, original.frames.last?.tokenCount)
        try drainOrdinary(fused); try drainOrdinary(original)
        XCTAssertEqual(fused.state.tokenLists[232]?.map(\.symbol), original.state.tokenLists[232]?.map(\.symbol))
        XCTAssertEqual(fused.point, original.point)
    }

    func testTargetMeaningChangedByArgumentFrameCompletionUsesTheOriginalBody() throws {
        let fused = try prepared(), original = try prepared()
        for job in [fused, original] {
            job.done = false
            job.preambleOnly.append(.control("storage"))
            let hook = TeXFrame([])
            hook.completesDocumentHook = .begin
            job.frames.append(hook)
        }
        XCTAssertTrue(try fused.executeTokenRegisterAssignment(fused.controlToken("store"), macro: macro(fused)))
        try original.macroCall(macro(original))
        XCTAssertEqual(fused.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old")
        var errors: [String] = []
        for job in [fused, original] {
            do { try drainOrdinary(job); XCTFail("The completed hook changed the live target") }
            catch { errors.append(String(describing: error)) }
        }
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(errors.first, errors.last)
    }

    func testObservableContextsAndLiveTargetFallBackBeforeReadingArguments() throws {
        for scenario in ["target", "hook", "globaldefs", "prefix", "outer", "alignment", "packing", "frame-limit"] {
            let job = try prepared()
            switch scenario {
            case "target": job.assign(.control("storage"), .countRegister(232), global: false)
            case "hook": job.afterAssignmentToken = job.controlToken("relax")
            case "globaldefs": job.state.globalDefinitions = -1
            case "prefix": job.assignmentPrefixes.insert(.long)
            case "outer": job.assign(.control("Outer"), .macro(TeXMacro(prefix: [], delimiters: [], body: [], optionalFirst: nil, isOuter: true)), global: false)
            case "alignment": job.tabularCellDepth = 0
            case "packing": job.isPackingRunningHead = true
            default: job.frames += Array(repeating: TeXFrame([]), count: 505)
            }
            let cursor = job.frames.last?.cursor
            XCTAssertFalse(try job.executeTokenRegisterAssignment(job.controlToken("store"), macro: macro(job)), scenario)
            XCTAssertEqual(job.frames.last?.cursor, cursor, scenario)
            XCTAssertEqual(job.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old", scenario)
        }
    }

    func testExpansionOnlyCallLeavesLeadingAssignmentUnexecuted() throws {
        let job = try prepared()
        XCTAssertTrue(try job.expandOne(job.controlToken("store")))
        XCTAssertEqual(job.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old")
        XCTAssertEqual(try job.raw()?.symbol, .control("storage"))
    }

    func testRedefinedDisplayOpeningRetainsItsOrdinaryDelimiterSite() throws {
        let job = try prepared()
        job.assign(.control("["), .macro(try macro(job)), global: false)
        let opening = job.controlToken("[")
        XCTAssertTrue(try job.expandOne(opening, ordinaryExecution: true))
        XCTAssertEqual(job.frames.last?.displayDelimiterSite, opening.point)
        XCTAssertEqual(job.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old")
        try drainOrdinary(job)
        XCTAssertEqual(job.messages, ["Stored"])
    }

    func testLongArgumentAvoidsReplayEvenOnTheOrdinaryAssignmentPath() throws {
        let call = String(repeating: "x", count: 8_000) + #"\Stop{tail}"#
        let fused = try prepared(call), original = try prepared(call)
        let fusedSteps = fused.steps, originalSteps = original.steps
        let fusedAllocated = fused.expansion.allocated, originalAllocated = original.expansion.allocated
        XCTAssertTrue(try fused.executeTokenRegisterAssignment(fused.controlToken("store"), macro: macro(fused)))
        try original.macroCall(macro(original))
        // Returning past the exhausted prefix also exposes the validated
        // argument to the ordinary balanced reader. Both paths avoid replay,
        // leaving just the ordinary scanner's fixed overhead. The fused
        // installation still charges for its actual continuation copy.
        XCTAssertEqual(original.expansion.allocated, originalAllocated)
        XCTAssertEqual(fused.expansion.allocated - fusedAllocated, try macro(fused).body.count - 5)
        try drainOrdinary(fused); try drainOrdinary(original)
        XCTAssertEqual(identity(fused.state.tokenLists[232] ?? []), identity(original.state.tokenLists[232] ?? []))
        XCTAssertEqual(fused.messages, original.messages)
        XCTAssertEqual(fused.messages, ["Stored"])
        // The indexed macro and the unindexed continuation now both
        // copy "Stored" in one step. The unindexed continuation also
        // scans "tail" in a single run now, saving another three reads.
        XCTAssertEqual((original.steps - originalSteps) - (fused.steps - fusedSteps), 9 + 3)
    }

    func testContinuationCopyStillUsesTheCumulativeAllocationBudget() throws {
        let job = try prepared()
        let definition = try macro(job)
        job.expansion = .init(allocated: 5_000_000 - (definition.body.count - 5) + 1)
        XCTAssertThrowsError(try job.executeTokenRegisterAssignment(job.controlToken("store"), macro: definition)) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.state.tokenLists[232]?.compactMap(\.symbol.literal).joined(), "old")
        XCTAssertEqual(try job.meaning(of: job.controlToken("result")), "macro:->before")
    }

    func testNonLongParagraphRetainsTheOriginalDiagnostic() throws {
        let source = #"\long\def\store#1\Stop#2{\storage{#1}}"#
        let fused = try prepared(#"A\par\Stop{tail}"#, extra: source), original = try prepared(#"A\par\Stop{tail}"#, extra: source)
        var errors: [String] = []
        for (job, optimized) in [(fused, true), (original, false)] {
            var definition = try macro(job)
            definition.isLong = false
            do {
                if optimized { _ = try job.executeTokenRegisterAssignment(job.controlToken("store"), macro: definition) }
                else { try job.macroCall(definition) }
                XCTFail("A non-long argument must reject a paragraph")
            } catch { errors.append(String(describing: error)) }
        }
        XCTAssertEqual(errors.count, 2)
        XCTAssertEqual(errors.first, errors.last)
    }
}
