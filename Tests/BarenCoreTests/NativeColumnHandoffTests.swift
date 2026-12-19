import Foundation
import XCTest
@testable import BarenCore

final class NativeColumnHandoffTests: XCTestCase {
    func testNativeOutputChecksOnlyPersistentFontState() {
        let original = FontRequest()
        var checked = Set<PartialKeyPath<FontRequest>>()
        func check<T>(_ key: WritableKeyPath<FontRequest, T>, _ value: T, line: UInt = #line) {
            checked.insert(key)
            var changed = original
            changed[keyPath: key] = value
            XCTAssertFalse(changed.hasSameNativeOutputState(as: original), line: line)
            XCTAssertFalse(original.hasSameNativeOutputState(as: changed), line: line)
        }
        XCTAssertTrue(original.hasSameNativeOutputState(as: original))
        check(\.isNull, true)
        check(\.face, .bold)
        check(\.explicitFields, true)
        check(\.sizeSP, 1)
        check(\.baselineSP, 2)
        check(\.spreadSP, 3)
        check(\.selectedRequestSP, 4)
        check(\.declaredSizeSP, 5)
        check(\.pending, true)
        check(\.selections, 1)
        check(\.acquisitionAdjustmentPending, true)
        check(\.verifiedSmallCapsFace, .times)
        check(\.verifiedSmallCapsFace, .palatino)
        var times = original, palatino = original
        times.verifiedSmallCapsFace = .times
        palatino.verifiedSmallCapsFace = .palatino
        XCTAssertFalse(times.hasSameNativeOutputState(as: palatino))
        var bold = times
        bold.verifiedSmallCapsFace = .timesBold
        XCTAssertFalse(times.hasSameNativeOutputState(as: bold))
        bold.verifiedSmallCapsFace = .palatinoBold
        XCTAssertFalse(palatino.hasSameNativeOutputState(as: bold))

        var deferred = original
        deferred.deferredBodySeries = NFSSDeferredBodySeries(requests: [], expectedMeaning: .characterConstant(0))
        XCTAssertTrue(deferred.hasSameNativeOutputState(as: original))

        // A new field needs an explicit decision about persistence.
        XCTAssertEqual(checked.count + 1, Mirror(reflecting: original).children.count)
    }

    func testColumnHandoffsDoNotEmbedWholeLayoutSnapshots() {
        // Every pending output alternative contributes to a worker's stack
        // frame, even for an ordinary document with no custom output routine.
        let layout = MemoryLayout<ParagraphLayout>.size
        XCTAssertLessThan(MemoryLayout<NativeColumnMaterial>.size, layout)
        XCTAssertLessThan(MemoryLayout<NativeColumnOutput>.size, layout)
        XCTAssertLessThan(MemoryLayout<NativeCustomOutput>.size, layout)
    }

    func testIdleLayoutDoesNotReserveEveryOptionalBoxAndFloat() {
        // On Apple silicon the old layout was 11,258 bytes. Multiple
        // temporaries in the nested probe, shipout and footer paths
        // exhausted a Swift task worker's stack. Bound the *value*, not
        // the size or number of boxes that a document can contain.
        XCTAssertLessThan(MemoryLayout<ParagraphLayout>.stride, 6 * 1024)
        XCTAssertLessThan(MemoryLayout<LayoutMark>.stride, MemoryLayout<TypesetFloat>.stride)
    }

    func testVerticalNodesDoNotReserveAStoredBoxPerEntry() {
        XCTAssertLessThan(MemoryLayout<NativeColumnNode>.stride, MemoryLayout<NativeStoredBoxMaterial>.stride)
    }

    private struct StoppedAfterColumn: Error {}
    private struct Reference: Decodable {
        struct Case: Decodable { let firstColumnTrace: [String] }
        let cases: [String: Case]
    }
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/native-column-handoff")
    }
    private let initial = #"""
    \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
    \paperwidth=8.5in\paperheight=11in
    \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
    \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
    \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
    \onecolumn\pagestyle{plain}
    """#

    // This intentionally stops at the internal handoff. Full returned-box,
    // folio, page-carry and physical-write behavior has separate tests in
    // NativeColumnOutputTests and the pinned original-engine verifier.
    private func firstColumn(_ name: String) throws -> (EngineJob, NativeColumnMaterial, StoredHorizontalBox, ParagraphLayout) {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let job = EngineJob(project: try ProjectInputs(files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#),
            "probe.cls": initial]), fontProfile: .computerModern)
        try job.advanceLayoutProbe()
        var captured: (NativeColumnMaterial, StoredHorizontalBox, ParagraphLayout)?
        job.pageProbe?.captureNativeColumnMaterial = { [unowned job] column in
            try job.withNativeColumnOutput(column, at: job.point) { box, material in
                captured = (column, box, material)
            }
            throw StoppedAfterColumn()
        }
        do {
            _ = try job.run("main.tex")
            XCTFail("The handoff probe must stop before physical output")
        } catch is StoppedAfterColumn {}
        let value = try XCTUnwrap(captured)
        return (job, value.0, value.1, value.2)
    }

    private func compareFirstColumn(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let (job, column, box, material) = try firstColumn(name)
        XCTAssertEqual(job.messages.filter { $0.hasPrefix("COL:") }, try XCTUnwrap(expected.cases[name]).firstColumnTrace, name)
        XCTAssertTrue(column.unsupportedReasons.isEmpty)
        XCTAssertNil(job.state.boxes[255])
        XCTAssertFalse(job.isMeasuringNativeColumn)
        XCTAssertFalse(job.isApplyingPageCounterActions)
        XCTAssertEqual(job.state.dimensions["maxdepth"], 5 * 65536)
        _ = try material.storedBoxPage(box, role: "body")
    }

    func testRealBox255PrecedesTheLiveHelperAndRestoresMaximumDepth() throws {
        try compareFirstColumn("01-one-line.tex")
    }
    func testNaturalCutPreservesTheLastLineDepthAndObservedPageTotal() throws {
        try compareFirstColumn("02-natural-deep-tail.tex")
    }
    func testEntryAssignmentSelectsTheCurrentHelperInTheSameJob() throws {
        try compareFirstColumn("03-entry-current-meaning.tex")
    }
    func testCopiedOutputHasIndependentStoredWritesWithoutExecutingThem() throws {
        let (job, _, box, material) = try firstColumn("04-copy-output-writes.tex")
        XCTAssertEqual(box.height, 1100 * 65536)
        // The original clearpage also contributes a real empty write. The
        // observed COL:shipped trace counts only the two nonempty writes.
        let contentWrites = box.writes.filter { id in
            if case .write(_, let tokens)? = job.io.storedWrites[id]?.operation { return !tokens.isEmpty }
            return false
        }
        XCTAssertEqual(contentWrites.count, 2)
        XCTAssertEqual(Set(box.writes).count, box.writes.count)
        XCTAssertTrue(box.writes.allSatisfy { job.io.storedWrites[$0] != nil })
        XCTAssertFalse(job.messages.contains { $0.hasPrefix("COL:shipped=") })
        let page = try material.storedBoxPage(box, role: "body")
        XCTAssertEqual(page.runs.map(\.texSlot), [65, 65])
        let first = try XCTUnwrap(page.runs.first)
        let second = try XCTUnwrap(page.runs.dropFirst().first)
        XCTAssertEqual(second.ySP - first.ySP, 550 * 65536)
    }
    func testDiscardedOutputDoesNotReviveTheOriginalPendingWrite() throws {
        let (job, column, box, material) = try firstColumn("05-discard-output-write.tex")
        XCTAssertTrue(box.writes.isEmpty)
        XCTAssertTrue(try material.storedBoxPage(box, role: "body").runs.isEmpty)
        XCTAssertTrue(column.deferredOperations.allSatisfy { job.io.pending[$0] == nil })
        XCTAssertFalse(job.messages.contains { $0.hasPrefix("COL:shipped=") })
    }
    func testOriginalChildrenRemainAvailableToLastboxAndSplit() throws {
        try compareFirstColumn("06-lastbox-and-split.tex")
    }
    func testNaturalGlueSurvivesRepacking() throws {
        try compareFirstColumn("07-natural-glue-repacking.tex")
    }
    func testLeadingWhatsitsCanFormAZeroGlyphColumn() throws {
        try compareFirstColumn("08-leading-whatsit-cut.tex")
    }
    func testReturnedBodyKeepsTheActualNaturalHeight() throws {
        try compareFirstColumn("10-frame-returned-kern.tex")
    }
    func testChainedAssignmentsObserveBox255AndTheConsumedOutputBox() throws {
        try compareFirstColumn("14-chained-assignment.tex")
    }
    func testOuterOutputAftergroupIsDiscardedAndInnerAftergroupRuns() throws {
        try compareFirstColumn("16-output-group-aftertokens.tex")
    }
    func testReturnedDepthRemainsAvailableForFutureFolioPlacement() throws {
        let (_, _, box, _) = try firstColumn("17-frame-returned-depth.tex")
        XCTAssertEqual(box.height, 550 * 65536)
        XCTAssertEqual(box.depth, 40 * 65536)
    }
}
