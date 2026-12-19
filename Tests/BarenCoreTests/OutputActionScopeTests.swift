import XCTest
@testable import BarenCore

final class OutputActionScopeTests: XCTestCase {
    private func entry(_ job: EngineJob) -> StandardOutputEntry {
        StandardOutputEntry(number: 17, marks: TeXMarkSnapshot(first: [0: [job.controlToken("entry")]]),
                            firstColumn: false, penalty: -10_000,
                            dimensions: StandardOutputDimensions(goal: 20, total: 15, flex: PageFlex(shrink: 2)))
    }

    func testCounterActionSharesEntryDimensionsAndRestoresTheCurrentPage() throws {
        let job = EngineJob(project: .memory([:]))
        job.io.shippingPage = 12
        job.activeOutputMarks = TeXMarkSnapshot(first: [0: [job.controlToken("outer")]])
        job.standardOutputDimensions = StandardOutputDimensions(goal: 8, total: 7, flex: PageFlex(shrink: 1))
        job.events.append(.textBoundary)
        let scope = job.activateStandardOutputEntry(entry(job))
        job.beginGroup(.output, semi: false)
        job.events.append(.textBoundary)
        let nested = job.enterOutputAction(page: 18, marks: TeXMarkSnapshot())
        XCTAssertEqual(job.io.shippingPage, 18)
        XCTAssertTrue(try XCTUnwrap(job.activeOutputMarks).first.isEmpty)
        XCTAssertEqual(job.standardOutputDimensions?.shrink, 2)
        job.standardOutputDimensions?.shrink = 5
        job.events.append(.textBoundary)
        job.discardOutputAction(nested)
        XCTAssertEqual(job.io.shippingPage, 17)
        XCTAssertEqual(job.activeOutputMarks?.first[0]?.first?.symbol.name, "entry")
        XCTAssertEqual(job.standardOutputDimensions?.shrink, 5)
        XCTAssertEqual(job.events.count, 2)
        XCTAssertEqual(job.groups.last?.kind, .output)
        try job.finishStandardOutputEntry(scope)
        XCTAssertEqual(job.events.count, 1)
        XCTAssertEqual(job.io.shippingPage, 12)
        XCTAssertEqual(job.activeOutputMarks?.first[0]?.first?.symbol.name, "outer")
        XCTAssertEqual(job.standardOutputDimensions?.goal, 8)
        XCTAssertEqual(job.standardOutputDimensions?.shrink, 1)
    }

    func testCounterCallbackKeepsChangedDimensionsAndUnwindsAfterErrors() throws {
        for fails in [false, true] {
            let job = EngineJob(project: .memory([:]))
            job.pageProfileActive = true
            let shrink = job.controlToken("pageshrink")
            var body = [shrink] + job.symbolList("7sp", shrink.point) + [job.controlToken("relax")]
            if fails {
                body += [job.controlToken("begingroup"), job.controlToken("aftergroup"),
                         job.controlToken("relax"), job.controlToken("UndefinedOutputAction")]
            }
            let macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
            job.assign(.control("cl@page"), .macro(macro), global: false)
            let scope = job.activateStandardOutputEntry(entry(job))
            job.beginGroup(.output, semi: false)
            job.afterGroupTokens[1] = [job.controlToken("ignored")]
            job.events.append(.textBoundary)
            func run() throws {
                try job.applyPageCounterActions(after: 17, marks: TeXMarkSnapshot(), withinOutputGroup: true)
            }
            if fails {
                XCTAssertThrowsError(try run()) {
                    XCTAssertTrue(String(describing: $0).contains("UndefinedOutputAction"), String(describing: $0))
                }
            } else {
                try run()
            }
            XCTAssertFalse(job.isApplyingPageCounterActions)
            XCTAssertEqual(job.saved.count, 1)
            XCTAssertEqual(job.groups.count, 1)
            XCTAssertEqual(job.afterGroupTokens.keys.sorted(), [1])
            XCTAssertEqual(job.events.count, 1)
            XCTAssertEqual(job.io.shippingPage, 17)
            XCTAssertEqual(job.activeOutputMarks?.first[0]?.first?.symbol.name, "entry")
            XCTAssertEqual(job.standardOutputDimensions?.shrink, 7)
            try job.finishStandardOutputEntry(scope)
            XCTAssertNil(job.standardOutputDimensions)
            XCTAssertTrue(job.afterGroupTokens.isEmpty)
        }
    }

    func testFailedEntryDiscardsOnlyItsOwnGroupsAndKeepsGlobalAssignments() {
        let job = EngineJob(project: .memory([:]))
        job.beginGroup(.simple, semi: false)
        job.afterGroupTokens[1] = [job.controlToken("kept")]
        let scope = job.activateStandardOutputEntry(entry(job))
        job.beginGroup(.output, semi: false)
        job.afterGroupTokens[2] = [job.controlToken("discarded")]
        job.beginGroup(.simple, semi: false)
        job.afterGroupTokens[3] = [job.controlToken("unbalanced")]
        job.assign(.control("local"), .characterConstant(11), global: false)
        job.assign(.control("persistent"), .characterConstant(12), global: true)
        job.events.append(.textBoundary)
        XCTAssertThrowsError(try job.finishStandardOutputEntry(scope)) {
            XCTAssertTrue(String(describing: $0).contains("Unbalanced standard-output entry action group"))
        }
        XCTAssertEqual(job.events.count, 0)
        XCTAssertEqual(job.saved.count, 1)
        XCTAssertEqual(job.groups.count, 1)
        XCTAssertEqual(job.groups.last?.kind, .simple)
        XCTAssertEqual(job.afterGroupTokens.keys.sorted(), [1])
        XCTAssertEqual(job.afterGroupTokens[1]?.first?.symbol.name, "kept")
        XCTAssertNil(job.io.shippingPage)
        XCTAssertNil(job.activeOutputMarks)
        XCTAssertNil(job.standardOutputDimensions)
        XCTAssertNil(job.getMeaning(job.controlToken("local")))
        guard case .characterConstant(12)? = job.getMeaning(job.controlToken("persistent")) else {
            return XCTFail("Expected a global assignment to survive the output groups")
        }
    }
}
