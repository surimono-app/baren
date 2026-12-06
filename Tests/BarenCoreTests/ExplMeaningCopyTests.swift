import Foundation
import XCTest
@testable import BarenCore

final class ExplMeaningCopyTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-meaning-copy")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-MEANING:") },
                           expected.trace, name)
        }
    }

    func testCurrentConstructorStages() throws { try compare("current-constructor-stages.tex") }
    func testCurrentGlobalSetter() throws { try compare("current-global-setter.tex") }
    func testVariantsAndSourceMeaning() throws { try compare("variants-and-source-meaning.tex") }
    func testSavedPrimitives() throws { try compare("saved-primitives.tex") }
    func testAssignmentCheckerOrder() throws { try compare("assignment-checker-order.tex") }
    func testScopeAndGlobaldefs() throws { try compare("scope-and-globaldefs.tex") }
    func testFloatingPointConstructorInheritsStages() throws { try compare("fp-constructor-inherits-stages.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
            "negative/defined-target.tex": "Control sequence already defined",
            "negative/undefined-name.tex": "Invalid csname token"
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
