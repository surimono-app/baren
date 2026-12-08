import Foundation
import XCTest
@testable import BarenCore

final class TableTraceTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/table-trace")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name + ".tex"])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-TABLE:") },
                           expected.trace, name)
        }
    }

    func testDefaultTraceConsumesUnexpandedArguments() throws { try compare("default") }
    func testEnabledAndDisabledTrace() throws { try compare("on-off") }
    func testCurrentOutputAndDiscardMeaningsAreCaptured() throws { try compare("capture-and-live") }
    func testLocalRestorationAndSavedSwitchMeaning() throws { try compare("scope-and-saved") }
    func testSwitchesCallTheCurrentMeaningSetter() throws { try compare("current-setter") }
    func testSwitchBodyRetainsProtectedSetterInEdef() throws { try compare("edef") }
    func testPendingAssignmentRunsAfterTheAliasChange() throws { try compare("assignment-callback") }
    func testGlobaldefsControlsAliasRestoration() throws { try compare("globaldefs") }
    func testTraceExecutesBetweenAlignmentRows() throws { try compare("between-rows") }
}
