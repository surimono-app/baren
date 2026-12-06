import Foundation
import XCTest
@testable import BarenCore

final class ExplMessageErrorTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String]; let errors: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-message-errors")
    }

    private func check(_ name: String, unsupported reason: String? = nil) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        for profile in [BarenEngineProfile.standard, .dvi] {
            if expected.exit == 0 && reason == nil {
                let result = try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-MESSAGE:") },
                               expected.trace, name)
            } else {
                let diagnostic = try reason ?? XCTUnwrap(expected.errors.first).replacingOccurrences(of: "! ", with: "")
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": source, "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(diagnostic) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }

    func testProtectedCallsAndSavedWrappersUseCurrentBase() throws { try check("protected-and-aliases.tex") }
    func testLiteralMessageArgumentsAreStringified() throws { try check("literal-arguments.tex") }
    func testExpandedMessageArgumentsExpandBeforeStringification() throws { try check("expanded-arguments.tex") }
    func testProtectedArgumentsRetainTheirNames() throws { try check("protected-argument.tex") }
    func testOmittedArgumentsAreEmpty() throws { try check("empty-arguments.tex") }
    func testFourMessageArgumentsReachTheTemplate() throws { try check("four-arguments.tex") }
    func testUndefinedMessageReportsItsModuleAndName() throws { try check("unknown-message.tex") }
    func testMessageTemplateIsLookedUpAtUseTime() throws { try check("redefined-message.tex") }
    func testErrorRedirectionRemainsExplicitlyUnsupported() throws {
        try check("redirection.tex", unsupported: #"Unsupported control sequence \msg_redirect_name:nnn"#)
    }
}
