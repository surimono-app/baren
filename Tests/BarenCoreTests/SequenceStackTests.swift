import Foundation
import XCTest
@testable import BarenCore

final class SequenceStackTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/sequence-stack")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-SEQ:") }, reference.cases[name]?.trace)
    }

    func testOrderAndStackAliases() throws { try compare("order") }
    func testEmptyConditionalsPreserveDestination() throws { try compare("empty") }
    func testGlobalSourceAndLocalDestinationScopes() throws { try compare("scopes") }
    func testExpandedAndNamedVariants() throws { try compare("variants") }
    func testUnexpandedTokensAndSelfDestination() throws { try compare("preservation") }
}
