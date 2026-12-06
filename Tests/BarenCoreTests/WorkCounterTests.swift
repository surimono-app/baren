import Foundation
import XCTest
@testable import BarenCore

final class WorkCounterTests: XCTestCase {
    func testMeasuredJobsCountEveryPassAndDoNotAccumulateAcrossCalls() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = #"""
        \documentclass{baren}
        \newcounter{probe}
        \begin{document}
        \ref{dest}\newpage
        \refstepcounter{probe}\label{dest}End.
        \end{document}
        """#
        try Data(source.utf8).write(to: directory.appendingPathComponent("main.tex"))
        let first = try Baren.measureJob(entry: "main.tex", root: directory)
        let again = try Baren.measureJob(entry: "main.tex", root: directory)
        XCTAssertEqual(first.work, again.work)
        XCTAssertEqual(first.work.passes, 2)
        XCTAssertGreaterThanOrEqual(first.work.sourceBytesRead, 2 * source.utf8.count)
        XCTAssertGreaterThan(first.work.executionSteps, first.work.budgetedTextBytes)
        XCTAssertGreaterThan(first.work.pushedTokens, 0)
        let one = "ABCD\\bye"
        try Data(one.utf8).write(to: directory.appendingPathComponent("main.tex"))
        let short = try Baren.measureJob(entry: "main.tex", root: directory)
        XCTAssertEqual(short.work.passes, 1)
        XCTAssertEqual(short.work.sourceBytesRead, one.utf8.count)
        XCTAssertEqual(short.work.budgetedTextBytes, 4)
    }
}
