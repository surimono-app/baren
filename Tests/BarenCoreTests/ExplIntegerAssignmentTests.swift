import Foundation
import XCTest
@testable import BarenCore

final class ExplIntegerAssignmentTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-int-assignment")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-INT-EQ:") },
                           expected.trace, name)
        }
    }

    func testAssignmentHooks() throws { try compare("assignment-hooks.tex") }
    func testCopyValues() throws { try compare("copy-values.tex") }
    func testCurrentBase() throws { try compare("current-base.tex") }
    func testNamedVariants() throws { try compare("named-variants.tex") }
    func testProtectedExpansion() throws { try compare("protected-expansion.tex") }
    func testSavedGlobal() throws { try compare("saved-global.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope-and-globaldefs.tex") }
    func testSourceNumberScanning() throws { try compare("source-number-scanning.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/undefined-name.tex": "Invalid csname token",
            "negative/undefined-source.tex": "Undefined control sequence",
            "negative/undefined-target.tex": "Unsupported control sequence"
        ]
        for (name, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                                  name + ": " + String(describing: error))
                }
            }
        }
    }
}
