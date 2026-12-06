import Foundation
import XCTest
@testable import BarenCore

final class ExplProtectedValueTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-protected-values")
    }

    private func input(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ name: String) throws {
        let expected = try XCTUnwrap(JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))).cases[name])
        XCTAssertEqual(expected.exit, 0)
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-KEEPVALUE:") },
                           expected.trace, name)
        }
    }

    func testNestedMacroTokensRemainUnexpanded() throws { try compare("macro-values.tex") }
    func testNumericAndTokenRegistersUseCurrentValues() throws { try compare("register-values.tex") }
    func testGroupsAndNamesResolveCurrentValues() throws { try compare("current-values.tex") }
    func testSavedUnexpandedPrimitiveIsRetained() throws { try compare("saved-unexpanded.tex") }
    func testProtectedVariablesYieldTheirBodies() throws { try compare("protected-variable.tex") }
    func testOriginalRejectedVariablesRemainErrors() throws {
        for name in ["undefined-variable", "undefined-name", "relax-variable"] {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": input("negative/" + name + ".tex"), "probe.cls": ""], engineProfile: profile))
            }
        }
    }
}
