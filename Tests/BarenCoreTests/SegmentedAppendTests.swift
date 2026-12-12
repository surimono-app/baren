import Foundation
import XCTest
@testable import BarenCore

final class SegmentedAppendTests: XCTestCase {
    private func setup() throws -> EngineJob {
        let source = #"""
        \long\def\Add#1#2{\edef#1{\unexpanded\expandafter{#1#2}}}
        \def\result{abcdefghijklmnopqrstuvwxyz0123456789}\Add\result{A}\bye
        """#
        let job = EngineJob(project: .memory(["main.tex": .text(source)]))
        _ = try job.run("main.tex")
        return job
    }

    private func result(_ job: EngineJob) throws -> TeXMacro {
        guard case .macro(let m)? = job.getMeaning(job.controlToken("result")) else {
            throw job.fail("Missing test macro")
        }
        return m
    }

    private func append(_ tail: String, to job: EngineJob) throws {
        let call = #"\result{"# + tail + "}"
        job.frames = [TeXFrame(TeXReader(file: "tail.tex", text: call), restoreAt: nil)]
        let handled = try job.executeUnexpandedMacroAppend(job.controlToken("Add"))
        XCTAssertTrue(handled)
    }

    func testSharedPrefixAndExecutingFrameSurviveLaterAssignments() throws {
        let job = try setup()
        let prefix = try XCTUnwrap(result(job).body.plain)
        job.allocated = 4_999_999
        try append("B", to: job)
        let first = try result(job)
        let table = try XCTUnwrap(first.body.segments)
        XCTAssertEqual(table.slices.map(\.count), [37, 1])
        prefix.withUnsafeBufferPointer { original in
            table.slices[0].withUnsafeBufferPointer { shared in
                XCTAssertEqual(original.baseAddress, shared.baseAddress)
            }
        }
        XCTAssertEqual(job.allocated, 5_000_000)
        try job.macroCall(first)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertTrue(frame.segmentedTokens === table)
        XCTAssertEqual(job.allocated, 5_000_000)
        XCTAssertThrowsError(try append("C", to: job)) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.allocated, 5_000_002, "The previous short tail was copied as well")
        XCTAssertTrue(try result(job).body.segments === table)
        job.allocated = 0
        try append("C", to: job)
        XCTAssertEqual(job.allocated, 2)
        XCTAssertEqual(try result(job).body.last?.symbol.literal, "C")
        XCTAssertEqual(frame.tokenCount, 38)
        for i in [37, 0, 36, 37, 2] {
            XCTAssertEqual(frame.token(at: i).symbol, first.body[i].symbol)
            XCTAssertEqual(frame.token(at: i).point, first.body[i].point)
        }
        XCTAssertEqual(frame.token(at: 37).symbol.literal, "B")
    }

    func testRepeatedEmptyTailDoesNotCopyOrChangeTheTable() throws {
        let job = try setup()
        try append("B", to: job)
        let table = try XCTUnwrap(result(job).body.segments)
        job.allocated = 5_000_000
        try append("", to: job)
        XCTAssertTrue(try result(job).body.segments === table)
        XCTAssertEqual(job.allocated, 5_000_000)
    }

    func testContiguousConsumerPaysOnceAndMutationDoesNotChangeAliases() throws {
        let job = try setup()
        try append("#", to: job)
        var updated = try result(job)
        let saved = updated
        XCTAssertEqual(saved.body.count, 39)
        XCTAssertEqual(saved.appendUnexpandedTokenCount, 38)
        XCTAssertNotNil(saved.body.segments)
        job.allocated = 5_000_000 - saved.body.count + 1
        XCTAssertThrowsError(try job.macroCall(saved)) {
            XCTAssertTrue(String(describing: $0).contains("TeX expansion limit exceeded"))
        }
        XCTAssertEqual(job.allocated, 5_000_001)
        job.allocated = 0
        try job.macroCall(saved)
        XCTAssertEqual(job.allocated, saved.body.count)
        let frame = try XCTUnwrap(job.frames.last)
        XCTAssertEqual(frame.tokenCount, 38)
        XCTAssertEqual(frame.token(at: 37).symbol.category, 6)
        XCTAssertEqual(frame.token(at: 37).point, saved.body[38].point)
        let array = try saved.body.tokens(in: job)
        try updated.body.tokens(in: job).withUnsafeBufferPointer { current in
            array.withUnsafeBufferPointer { cached in XCTAssertEqual(cached.baseAddress, current.baseAddress) }
        }
        XCTAssertEqual(job.allocated, saved.body.count)
        try updated.editBody(in: job) { $0.removeLast(2) }
        XCTAssertNil(updated.appendUnexpandedTokenCount)
        XCTAssertNil(updated.body.segments)
        XCTAssertEqual(updated.body.count, 37)
        XCTAssertEqual(saved.body.count, 39)
        XCTAssertEqual(saved.body.last?.symbol.category, 6)
        XCTAssertEqual(array.count, 39)
    }

    func testGrowingTableRemainsBoundedAndPreservesEveryEncodedToken() throws {
        let job = try setup()
        var expected = try result(job).body.map(\.symbol)
        job.allocated = 0
        for i in 0..<400 {
            let count = (i * 7) % 19 + 1
            let suffix = (i % 13 == 0) ? "#" : "Z"
            try append(String(repeating: suffix, count: count), to: job)
            let macro = try result(job)
            let ranges = macro.body.ranges
            XCTAssertLessThanOrEqual(ranges.count, 18)
            for (a, b) in zip(ranges, ranges.dropFirst()) {
                XCTAssertGreaterThanOrEqual(a.count, 2 * b.count)
            }
            let symbol: TeXSymbol = suffix == "#" ? .character("#", 6) : .character("Z", 11)
            expected += Array(repeating: symbol, count: count * (suffix == "#" ? 2 : 1))
            XCTAssertEqual(macro.body.count, expected.count)
        }
        XCTAssertEqual(try result(job).body.map(\.symbol), expected)
        XCTAssertLessThan(job.allocated, 20 * expected.count)
    }

    func testInheritedDefinitionsDoNotShareAContiguousAllocationOrCursor() throws {
        let parent = try setup()
        try append("#", to: parent)
        let original = try result(parent)
        let child = EngineJob(project: .memory([:]))
        child.inheritTeXState(from: parent)
        let inherited = try result(child)
        XCTAssertTrue(original.body.segments === inherited.body.segments)
        let count = original.body.count
        child.allocated = 0
        let materialized = try inherited.body.tokens(in: child)
        XCTAssertEqual(child.allocated, count)
        parent.allocated = 5_000_000 - count + 1
        XCTAssertThrowsError(try original.body.tokens(in: parent))
        XCTAssertEqual(parent.allocated, 5_000_001)
        _ = try inherited.body.tokens(in: child)
        XCTAssertEqual(child.allocated, count)
        parent.allocated = 0
        let other = try original.body.tokens(in: parent)
        XCTAssertEqual(parent.allocated, count)
        materialized.withUnsafeBufferPointer { a in
            other.withUnsafeBufferPointer { b in XCTAssertNotEqual(a.baseAddress, b.baseAddress) }
        }
    }

    func testIndexedBodyUsesIndependentReadersAcrossRetainedSlices() throws {
        let job = try setup()
        try append("B", to: job)
        var macro = try result(job)
        try macro.validateDefinition(in: job)
        XCTAssertEqual(macro.branchLiterals, [0: 38])
        try job.macroCall(macro)
        let a = try XCTUnwrap(job.frames.last)
        try job.macroCall(macro)
        let b = try XCTUnwrap(job.frames.last)
        XCTAssertTrue(a !== b)
        XCTAssertTrue(a.segmentedTokens === b.segmentedTokens)
        XCTAssertNotNil(a.segmentedTokens)
        XCTAssertEqual(a.branchLiteralLengths, [0: 38])
        XCTAssertEqual(b.branchLiteralLengths, [0: 38])
        for i in 0..<38 {
            XCTAssertEqual(a.token(at: i).symbol, macro.body[i].symbol)
            XCTAssertEqual(b.token(at: 37 - i).symbol, macro.body[37 - i].symbol)
        }
    }

    func testCancelledMaterializationDoesNotPublishTheCacheEntry() async throws {
        let task = Task.detached {
            let job = try self.setup()
            try self.append("#", to: job)
            let saved = try self.result(job)
            job.allocated = 0
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try saved.body.tokens(in: job)
                XCTFail("A cancelled copy must not be installed")
            } catch is CancellationError { }
            XCTAssertEqual(job.allocated, 0)
        }
        try await task.value
    }

    func testEncodedOverflowUsesOriginalDefinitionScanner() throws {
        let initial = String(repeating: "A", count: 249_995)
        let prefix = #"\long\def\Add#1#2{\edef#1{\unexpanded\expandafter{#1#2}}}\def\result{"#
        let calls = #"}\Add\result{#}\Add\result{B}\Add\result{#}"#
        let accepted = EngineJob(project: .memory(["main.tex": .text(prefix + initial + calls + #"\bye"#)]))
        _ = try accepted.run("main.tex")
        let value = try result(accepted)
        XCTAssertEqual(value.body.count, 250_000)
        XCTAssertEqual(value.appendUnexpandedTokenCount, 249_998)
        XCTAssertNotNil(value.body.segments)
        let rejected = EngineJob(project: .memory(["main.tex": .text(prefix + initial + "A" + calls + #"\bye"#)]))
        XCTAssertThrowsError(try rejected.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Expanded token list is too large"), String(describing: $0))
        }
        XCTAssertEqual(try result(rejected).body.count, 249_999)
    }

    func testOriginalTracesIncludingLongRepeatedAppend() throws {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/segmented-macro-append")
        let reference = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: directory.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(reference["cases"] as? [String: [String: Any]])
        XCTAssertEqual(cases.count, 6)
        for name in cases.keys.sorted() {
            let source = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
            let job = EngineJob(project: try ProjectInputs(files: ["main.tex": source, "probe.cls": initial]),
                                fontProfile: .computerModern)
            let output = try job.run("main.tex")
            let trace = output.messages.filter { $0.hasPrefix("SHARE:") }
            XCTAssertEqual(trace, cases[name]?["trace"] as? [String], name)
        }
    }
}
