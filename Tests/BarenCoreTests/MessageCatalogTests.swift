import Foundation
import XCTest
@testable import BarenCore

final class MessageCatalogTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/message-catalog")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-MSG:") }, reference.cases[name]?.trace)
    }

    func testGlobalDeclarationsAndOptionalHelp() throws { try compare("declarations") }
    func testLocalRedefinitionRestoresPreviousTemplate() throws { try compare("scopes") }
    func testUnexpandedAndExpandedMessageTemplates() throws { try compare("expansion") }

    func testDuplicateDeclarationAndInvalidParameterAreRejected() throws {
        for body in [
            #"\msg_new:nnn{probe}{same}{A}\msg_new:nnn{probe}{same}{B}"#,
            #"\msg_new:nnn{probe}{bad}{#5}"#
        ] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: [
                "main.tex": #"\documentclass{baren}\ExplSyntaxOn "# + body
                    + #"\ExplSyntaxOff\begin{document}X\end{document}"#
            ]))
        }
    }
}
