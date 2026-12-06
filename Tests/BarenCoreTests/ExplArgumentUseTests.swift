import Foundation
import XCTest
@testable import BarenCore

final class ExplArgumentUseTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-argument-use")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-USE:") }, expected.trace, name)
        }
    }

    func testDiscardFunctionsConsumeExactlyTwoThroughNineArguments() throws { try compare("arities.tex") }
    func testDiscardedTokensAreNotExpandedAndAcceptParagraphs() throws { try compare("unexpanded-long.tex") }
    func testGlobalAndLongPrefixesReachTheFollowingDefinition() throws { try compare("prefix.tex") }
    func testDiscardFunctionsDoNotConsumeAssignmentHooks() throws { try compare("assignment-order.tex") }
    func testConcatenationAndReorderingPreserveArgumentTokens() throws { try compare("sequence.tex") }

    func testOuterTokensAndInvalidAssignmentPrefixesRemainErrors() throws {
        let boundaries = [
            "negative/outer.tex": "Forbidden outer control sequence",
            "negative/invalid-prefix.tex": "Invalid assignment after global prefix"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                              name + ": " + String(describing: error))
            }
        }
    }
}
