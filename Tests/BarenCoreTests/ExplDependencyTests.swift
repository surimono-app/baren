import Foundation
import XCTest
@testable import BarenCore

final class ExplDependencyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-dependency")

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-DEPEND:") },
                       expected.cases[name + ".tex"]?.trace)
    }

    func testEarlierAndEqualLiteralDatesPass() throws { try compare("literal-dates") }
    func testVariableDateIsReadForEachInvocation() throws { try compare("variable-dates") }
    func testLocalFormatDateRestores() throws { try compare("local-date") }
    func testProtectedCheckSurvivesExpandedDefinition() throws { try compare("protected-expansion") }
    func testMismatchCallsTheCurrentErrorHandlerWithDateAndFile() throws { try compare("mismatch-callback") }
    func testMismatchClosesItsComparisonBeforeCallingTheErrorHandler() throws { try compare("callback-condition-depth") }

    func testFutureDatesAndMissingFormatDatesAreRejected() throws {
        for name in ["future-literal", "future-variable", "missing-format-date", "relax-format-date"] {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: "{article}", with: "{baren}")
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source])) {
                XCTAssertTrue(String(describing: $0).contains("LaTeX3 dependency"), String(describing: $0))
            }
        }
    }
}
