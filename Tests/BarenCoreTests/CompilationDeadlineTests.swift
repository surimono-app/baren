import Foundation
import XCTest
@testable import BarenCore

final class CompilationDeadlineTests: XCTestCase {
    func testAbortedWriteDoesNotPublishOrChangeNextJob() throws {
        let files = ["job.tex": #"\immediate\openout3=note.txt \immediate\write3{ok}\immediate\closeout3"#]
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 8) {
            try Baren.compileProject(entry: "job.tex", files: files, onEvent: { event in
                if case .wroteVirtualFile("note.txt") = event { Thread.sleep(forTimeInterval: 0.02) }
            })
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        let retry = try Baren.withTimeLimit(milliseconds: 20_000) {
            try Baren.compileProject(entry: "job.tex", files: files)
        }
        XCTAssertEqual(retry.auxiliary.files["note.txt"], "ok\n")
    }

    func testNestedLimitInheritsEarlierDeadline() throws {
        // A longer inner budget cannot extend its caller's deadline.
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: 5) {
            try Baren.withTimeLimit(milliseconds: 30_000) {
                Thread.sleep(forTimeInterval: 0.015)
                return try Baren.compile(entry: "ok.tex", files: ["ok.tex": "OK"])
            }
        }) { XCTAssertEqual(String(describing: $0), "Compilation time limit exceeded") }
        XCTAssertThrowsError(try Baren.withTimeLimit(milliseconds: -1) { 42 })
        XCTAssertEqual(try Baren.withTimeLimit(milliseconds: nil) { 42 }, 42)
    }

    func testAnAttemptPassesOnlyAnInterruption() throws {
        XCTAssertEqual(try JobDeadline.attempt { 42 }, 42)
        XCTAssertNil(try JobDeadline.attempt { () throws -> Int in throw BarenError("Not here") })
        XCTAssertThrowsError(try JobDeadline.attempt { () throws -> Int in throw BarenTimeLimitError() }) {
            XCTAssertTrue($0 is BarenTimeLimitError, "\($0)")
        }
        XCTAssertThrowsError(try JobDeadline.attempt { () throws -> Int in throw CancellationError() }) {
            XCTAssertTrue($0 is CancellationError, "\($0)")
        }
    }
}
