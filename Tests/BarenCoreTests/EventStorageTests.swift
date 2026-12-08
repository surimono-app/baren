import XCTest
@testable import BarenCore

final class EventStorageTests: XCTestCase {
    private func source(groups: Int) -> String {
        #"\documentclass{baren}\begin{document}"# + "\n" +
            String(repeating: "{}", count: groups) + "\n" +
            #"A{}V f{}fi {\hbadness=700\setbox0=\hbox{f{}fi}\copy0} $x_2$\end{document}"#
    }

    func testEmptyGroupsRetainEveryExecutionBoundaryAndReadStep() throws {
        func evaluate(_ groups: Int) throws -> (EngineJob, EngineResult) {
            let job = EngineJob(project: .memory(["main.tex": .text(source(groups: groups))]),
                                fontProfile: .computerModern)
            return (job, try job.run("main.tex"))
        }
        let (smallJob, small) = try evaluate(1)
        let (largeJob, large) = try evaluate(2001)
        func boundaries(_ result: EngineResult) -> Int {
            result.events.reduce(0) { count, event in
                if case .textBoundary = event { return count + 1 }
                return count
            }
        }
        XCTAssertEqual(boundaries(large) - boundaries(small), 4000)
        XCTAssertEqual(large.events.count - small.events.count, 4000)
        XCTAssertEqual(largeJob.steps - smallJob.steps, 4000)
        XCTAssertEqual(large.messages, small.messages)
    }

    func testGroupHeavyReplayPreservesGlyphsBoxesAndParameterRestoration() throws {
        let small = try Baren.compile(entry: "main.tex", files: ["main.tex": source(groups: 1)],
                                      fontProfile: .computerModern)
        let large = try Baren.compile(entry: "main.tex", files: ["main.tex": source(groups: 2001)],
                                      fontProfile: .computerModern)
        XCTAssertEqual(try Baren.json(large), try Baren.json(small))
        let body = try XCTUnwrap(large.pages.first).runs.filter { $0.role == "body" }
        XCTAssertEqual(Array(body.prefix(4).map(\.texSlot)), [65, 86, 102, 12])
        XCTAssertEqual(body[1].xSP, body[0].xSP + body[0].advanceSP)
    }
}
