import Foundation
import XCTest
@testable import BarenCore

final class ExplCSEqualityTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-cs-equality")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-EQ:") },
                           expected.trace, name)
        }
    }

    func testCurrentBase() throws { try compare("current-base.tex") }
    func testMacroMeaning() throws { try compare("macro-meaning.tex") }
    func testNamedVariants() throws { try compare("named-variants.tex") }
    func testParameterMeaning() throws { try compare("parameter-meaning.tex") }
    func testPredicateExpansion() throws { try compare("predicate-expansion.tex") }
    func testPrimitiveAndRegisterAlias() throws { try compare("primitive-and-register-alias.tex") }
    func testSavedExpansionSelectors() throws { try compare("saved-expansion-selectors.tex") }
    func testSavedPrimitive() throws { try compare("saved-primitive.tex") }
    func testUndefinedAndRelax() throws { try compare("undefined-and-relax.tex") }

    func testOriginalRejectedInputsRemainErrors() throws {
        let boundaries = [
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
