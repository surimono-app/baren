import XCTest
@testable import BarenCore

final class AlignmentCallbackTests: XCTestCase {
    private func compileFixture(_ name: String) throws -> CompilationOutput {
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: tests.appendingPathComponent("Fixtures/noalign-callbacks/\(name).tex"))
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        return try Baren.compileProject(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
    }

    func testAfterAssignmentRunsBeforeInterrowMaterialAndRetainsGlobalChanges() throws {
        let result = try compileFixture("afterassignment")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-AFTER:7", "BAREN-AFTER:5", "BAREN-OUTER:5"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    func testNestedAfterGroupObservesRestoredLocalState() throws {
        let result = try compileFixture("aftergroup")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-GROUP:8", "BAREN-INNER:8", "BAREN-GROUP:4", "BAREN-OUTER:4"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "ABCDEF")
    }

    func testPrimitiveAlignmentUsesTheSameCallbackOrder() throws {
        let result = try compileFixture("primitive")
        XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                       ["BAREN-ASSIGNED:5", "BAREN-GROUPED:5", "BAREN-OUTER:2"])
        XCTAssertEqual(result.document.pages.flatMap(\.runs).map(\.text).joined(), "abcd")
    }
}
