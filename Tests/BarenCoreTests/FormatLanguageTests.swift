import Foundation
import XCTest
@testable import BarenCore

final class FormatLanguageTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/format-language")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixture.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixture.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-LANG:") }, expected.cases[name]?.trace)
    }

    func testInitialNameMatchesThePinnedEnglishFormat() throws { try compare("defaults") }
    func testLanguageRegisterDoesNotRenameTheMacro() throws { try compare("register-independent") }
    func testLocalNameRestoresAtGroupEnd() throws { try compare("group-local") }
    func testGlobalAssignmentDoesNotChangeACapturedAlias() throws { try compare("global-and-alias") }

    func testNameChangesAreIsolatedBetweenCompilationJobs() throws {
        try compare("global-and-alias")
        try compare("defaults")
    }
}
