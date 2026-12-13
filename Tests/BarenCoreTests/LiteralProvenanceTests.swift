import XCTest
@testable import BarenCore

final class LiteralProvenanceTests: XCTestCase {
    // Flushing the paragraph probe at a poll splits a single physical line
    // into multiple events, changing Reader source columns as costs evolve.
    func testDeadlinePollingKeepsOneOriginAcrossFileAndMacroRuns() throws {
        let literal = String(repeating: "alpha beta gamma ", count: 150)
        let header = #"\documentclass{probe}\pagestyle{empty}\begin{document}\everypar{\relax}"#
        for macro in [false, true] {
            let source = header + (macro ? "\\def\\msg{\n\(literal)}\n" : "\n")
                + "prefix\n" + (macro ? "\\msg" : literal) + #"\par\end{document}"#
            let project = try ProjectInputs(files: [
                "main.tex": source,
                "probe.cls": #"\def\normalsize{\fontsize{10}{12}\selectfont}\normalsize"#
            ])
            var referenceSteps: Int?
            for initial in [Int.max, 1, 500, 980] {
                let job = EngineJob(project: project, fontProfile: .computerModern)
                job.cancellationCheckAt = initial
                let result = try job.run("main.tex")
                let events = result.events.compactMap { event -> (String, SourcePoint)? in
                    guard case let .text(text, point) = event, point.line == (macro ? 2 : 3),
                          text.contains("alpha") else { return nil }
                    return (text, point)
                }
                XCTAssertEqual(events.count, 1)
                XCTAssertEqual(events.first?.0.count, literal.utf8.count)
                XCTAssertEqual(events.first?.1, SourcePoint(file: "main.tex", line: macro ? 2 : 3, column: 1))
                if let referenceSteps {
                    XCTAssertEqual(job.steps, referenceSteps)
                    XCTAssertGreaterThan(job.cancellationCheckAt, job.steps)
                    XCTAssertLessThanOrEqual(job.cancellationCheckAt - job.steps, 1024)
                } else {
                    referenceSteps = job.steps
                }
            }
        }
    }
}
