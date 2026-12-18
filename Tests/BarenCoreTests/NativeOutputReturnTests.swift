import Foundation
import XCTest
@testable import BarenCore

final class NativeOutputReturnTests: XCTestCase {
    private let source = SourcePoint(file: "output.tex", line: 2, column: 5)

    func testEmptyAndMarkOnlyReturnsNeverConvertTheSuffix() throws {
        var builder = NativeOutputReturn.Builder()
        func unexpected() throws -> [NativeOutputContribution] {
            throw BarenError("A nonpainting prefix must leave the suffix in its column")
        }
        guard case let .prefix(empty) = try builder.finish(suffix: unexpected) else { return XCTFail() }
        XCTAssertTrue(empty.isEmpty)
        builder.append(.mark(.write(4), source))
        builder.append(.mark(.savePosition(9), source))
        guard case let .prefix(marks) = try builder.finish(suffix: unexpected) else { return XCTFail() }
        XCTAssertEqual(marks.map { $0.0.deferredOperationID }, [4, 9])
        XCTAssertEqual(marks.map { $0.1 }, [source, source])
    }

    func testFirstContributionPromotesThePrefixWithoutReassigningWrites() {
        let stored = StoredHorizontalBox(id: 1, material: 1, writes: [], width: 5, height: 2, depth: 1)
        let triggers: [NativeOutputContribution] = [
            .mark(.anchor("a"), source), .box(stored, writes: [:], source),
            .glue(TeXGlue()), .kern(0), .penalty(0)
        ]
        for trigger in triggers {
            var builder = NativeOutputReturn.Builder()
            builder.append(.mark(.write(4), source))
            builder.append(trigger)
            builder.append(.mark(.savePosition(9), source))
            var reads = 0
            let result = builder.finish { reads += 1; return [.kern(6)] }
            guard case let .contributions(nodes, suffix) = result,
                  nodes.count == 3, case let .mark(.write(4), writeAt) = nodes[0],
                  case let .mark(.savePosition(9), saveAt) = nodes[2],
                  suffix.count == 1, case .kern(6) = suffix[0] else {
                return XCTFail("Lost a contribution or its suffix")
            }
            XCTAssertEqual(reads, 1)
            XCTAssertEqual(writeAt, source)
            XCTAssertEqual(saveAt, source)
        }
    }

    func testEngineCreatesOnePendingOccurrencePerReturnedWriteOrPosition() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": "A"]))
        let write = TeXFileState.Deferred(operation: .write(16, []), point: source)
        let position = TeXFileState.Deferred(operation: .savePosition, point: source)
        let writeID = try job.queueOperation(write, stored: true)
        let positionID = try job.queueOperation(position, stored: true)
        let marks: [PackedVerticalNode] = [
            .deferredIO(writeID, savesPosition: false, source),
            .deferredIO(positionID, savesPosition: true, source)
        ]
        let prefix = try job.prepareReturnedOutputMaterial(marks, at: source)
        let onlyMarks = try prefix.finish { throw BarenError("Unexpected suffix conversion") }
        guard case let .prefix(entries) = onlyMarks, entries.count == 2,
              case let .write(w) = entries[0].0, case let .savePosition(p) = entries[1].0 else {
            return XCTFail("Expected an unexecuted write and save position")
        }
        XCTAssertTrue(job.io.pending[w] === write)
        XCTAssertTrue(job.io.pending[p] === position)
        XCTAssertEqual(job.io.pending.count, 2)

        let mixed = try job.prepareReturnedOutputMaterial(marks + [.destination("target", source)], at: source)
        guard case let .contributions(nodes, _) = mixed.finish(suffix: { [] }), nodes.count == 3,
              case let .mark(.write(w2), _) = nodes[0], case let .mark(.savePosition(p2), _) = nodes[1],
              case .mark(.anchor("target"), _) = nodes[2] else {
            return XCTFail("Destination must reenter the contribution list after both operations")
        }
        XCTAssertNotEqual(w2, w)
        XCTAssertNotEqual(p2, p)
        XCTAssertTrue(job.io.pending[w2] === write)
        XCTAssertTrue(job.io.pending[p2] === position)
        XCTAssertEqual(job.io.pending.count, 4)
        XCTAssertEqual(job.io.storedWrites.count, 2)
        XCTAssertThrowsError(try job.prepareReturnedOutputMaterial([.previousDepth(0)], at: source)) {
            XCTAssertTrue(String(describing: $0).contains("previous-depth control node"))
        }
    }

    func testTwoOccurrencesOfOneWriteSurviveAReturnedRule() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": "A"]))
        let write = TeXFileState.Deferred(operation: .write(16, []), point: source)
        let id = try job.queueOperation(write, stored: true)
        let item = PackedVerticalNode.deferredIO(id, savesPosition: false, source)
        let prepared = try job.prepareReturnedOutputMaterial(
            [item, .rule(width: nil, height: 2, depth: 1, point: source), item], at: source)
        guard case let .contributions(nodes, _) = prepared.finish(suffix: { [] }), nodes.count == 3,
              case let .mark(.write(first), _) = nodes[0], case let .box(rule, _, _) = nodes[1],
              case let .mark(.write(last), _) = nodes[2] else { return XCTFail("Missing returned rule") }
        XCTAssertEqual(rule.representedVerticalNodeType, 3)
        XCTAssertTrue(rule.hasRunningRuleWidth)
        XCTAssertNotEqual(first, last)
        XCTAssertTrue(job.io.pending[first] === write)
        XCTAssertTrue(job.io.pending[last] === write)
        XCTAssertEqual(job.io.pending.count, 2)
    }

    private func shipped(_ pages: [[String]], returning material: NativeOutputReturn = .prefix([]),
                         frame: Bool = true, custom: Bool = true) throws -> NativeCustomOutput {
        let metrics = try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm))
        let layout = ParagraphLayout(metrics: metrics)
        let result = pages.map { ids in
            var page = BarenPage(widthSP: 100, heightSP: 100)
            page.anchors = ids.map { PageAnchor(id: $0, xSP: 0, ySP: 0) }
            return page
        }
        return NativeCustomOutput(pages: result, returned: material, material: layout,
            pageNumber: 3, maximumDepth: 2, verticalPageSize: 10, holdingInserts: 0,
            customOutputAt: custom ? source : nil, standardFrameLayout: frame ? layout : nil)
    }

    func testDeferredClearRequiresAnUnchangedRoutineFrameAndShippedPages() throws {
        let point = SourcePoint(file: "clear.tex", line: 9, column: 4)
        let output = try shipped([[], []], returning: .prefix([(.write(3), source)]))
        let prefix = try output.deferredFloatPrefix(matching: source, at: point)
        XCTAssertEqual(prefix.map { $0.0.deferredOperationID }, [3])
        XCTAssertEqual(prefix.map { $0.1 }, [source])
        XCTAssertThrowsError(try output.deferredFloatPrefix(matching: point, at: point))
        XCTAssertThrowsError(try output.deferredFloatPrefix(matching: nil, at: point))
        let standard = try shipped([[]], custom: false)
        XCTAssertTrue(try standard.deferredFloatPrefix(matching: nil, at: point).isEmpty)
        XCTAssertThrowsError(try standard.deferredFloatPrefix(matching: source, at: point))
        let contributions = NativeOutputReturn.contributions([.kern(0)], suffix: [])
        for invalid in try [shipped([]), shipped([[]], frame: false), shipped([[]], returning: contributions)] {
            XCTAssertThrowsError(try invalid.deferredFloatPrefix(matching: source, at: point)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point, point)
            }
        }
    }

    func testPageLimitAllowsZeroOrMultipleAdditionalSheetsWithinCapacity() throws {
        try PhysicalPageLimit.check(after: 4095)
        try PhysicalPageLimit.check(2, after: 4094)
        try PhysicalPageLimit.check(0, after: 4096)
        for (count, existing) in [(1, 4096), (2, 4095), (Int.max, 1), (-1, 0), (0, -1)] {
            XCTAssertThrowsError(try PhysicalPageLimit.check(count, after: existing)) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Page limit exceeded")
            }
        }
    }

    func testDestinationsAreUniqueAcrossAllShippedPagesAndEarlierOutput() throws {
        var names: Set<String> = ["old"]
        try shipped([]).registerShippedDestinations(in: &names)
        try shipped([["first"], [], ["last"]]).registerShippedDestinations(in: &names)
        XCTAssertEqual(names, ["old", "first", "last"])
        for pages in [[[""]], [["old"]], [["new", "new"]], [["new"], ["new"]]] {
            let result = try shipped(pages)
            var ordinary = names
            XCTAssertThrowsError(try result.registerShippedDestinations(in: &ordinary)) {
                XCTAssertTrue($0 is BarenError)
            }
            var deferred = names
            XCTAssertThrowsError(try result.registerShippedDestinations(in: &deferred, deferredAt: source)) {
                XCTAssertEqual(($0 as? EngineDiagnostic)?.point, self.source)
            }
        }
    }

    func testOnlyReinstalledSuffixContributesRebuiltDestinations() throws {
        let metrics = try TeXFontMetrics(data: Data(PackageResources.barenroman_tfm))
        func output(_ returned: NativeOutputReturn, goal: Int64 = 10) -> NativeCustomOutput {
            NativeCustomOutput(pages: [], returned: returned, material: ParagraphLayout(metrics: metrics),
                               pageNumber: 1, maximumDepth: 2, verticalPageSize: goal,
                               holdingInserts: 0, customOutputAt: nil)
        }
        XCTAssertNil(try output(.prefix([])).rebuiltDestinations(hasCarriedNotes: true))
        let returned = NativeOutputReturn.contributions([.mark(.anchor("new"), source)],
            suffix: [.mark(.anchor("old"), source), .mark(.write(3), source)])
        XCTAssertEqual(try output(returned).rebuiltDestinations(hasCarriedNotes: false), ["old"])
        XCTAssertThrowsError(try output(returned).rebuiltDestinations(hasCarriedNotes: true))
        XCTAssertThrowsError(try output(returned, goal: 0).rebuiltDestinations(hasCarriedNotes: false))
    }

    func testFailedSuffixCannotFallBackToAPrefix() {
        var builder = NativeOutputReturn.Builder()
        builder.append(.mark(.anchor("a"), source))
        XCTAssertThrowsError(try builder.finish { throw BarenError("Unsupported suffix") })
    }
}
