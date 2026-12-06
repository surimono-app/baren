import Foundation
import XCTest
@testable import BarenCore

final class LengthMacroTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/length-macros")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-LENGTH:") }, reference.cases[name]?.trace)
    }


    func testRegisterNumberCanBeginTheValueArgument() throws { try compare("split-register") }
    func testLocalGlobalAndAfterassignmentMatchPrimitiveAssignment() throws { try compare("scopes-and-hooks") }
    func testExpandedTargetsAndGlueExpressions() throws { try compare("expanded-targets") }
    func testTokensFollowingTheLengthAreNotDiscarded() throws { try compare("raw-assignment-tail") }
    func testLiteralTextFollowingTheLengthIsTypeset() throws {
        try compare("literal-tail")
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": #"""
        \documentclass{baren}\newlength\probeLength\begin{document}
        \setlength{\probeLength}{2pt trailing}\addtolength{\probeLength}{3pt words}
        \end{document}
        """#])
        let text = output.pages.flatMap { $0.runs }.map { $0.text }.joined()
        XCTAssertTrue(text.contains("trailing"), text)
        XCTAssertTrue(text.contains("words"), text)
    }
}
