import Foundation
import XCTest
@testable import BarenCore

final class ExplTableRowSupportTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
    }

    private func input(_ family: String, _ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(family).appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func compare(_ family: String, prefix: String, cases: [String]) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent(family).appendingPathComponent("expected.json")))
        for name in cases {
            let expected = try XCTUnwrap(reference.cases[name])
            XCTAssertEqual(expected.exit, 0, family + "/" + name)
            for profile in [BarenEngineProfile.standard, .dvi] {
                let result = try Baren.compile(entry: "main.tex",
                    files: ["main.tex": input(family, name), "probe.cls": ""], engineProfile: profile)
                XCTAssertEqual(result.messages.filter { $0.hasPrefix(prefix) }, expected.trace, family + "/" + name)
            }
        }
    }

    func testControlSequenceNamesKeepEscapeAndCurrentHelperSemantics() throws {
        try compare("expl-cs-to-str", prefix: "BAREN-CSSTR:", cases: [
            "control-names.tex", "escape-characters.tex", "ordinary-and-active.tex",
            "saved-and-current-helper.tex", "current-string-helper.tex", "expanded-name-and-assignment.tex",
        ])
    }

    func testLeftSequenceAssignmentsKeepTokensSettersAndAlignmentScope() throws {
        try compare("expl-sequence-left", prefix: "BAREN-ALIGN:", cases: [
            "sequence-noalign.tex", "named-inline-noalign.tex", "scope-noalign.tex",
            "current-setters-and-saved-alias.tex", "items-and-variants.tex", "current-tail-helper.tex",
        ])
    }

    func testGlobalIntegerExpressionsKeepProtectedAssignmentSemantics() throws {
        try compare("expl-integer-global-set", prefix: "BAREN-GSET:", cases: [
            "assignment-hook.tex", "current-and-saved-primitives.tex", "global-expression-scope.tex",
            "noalign-global-expression.tex", "protected-expanded.tex", "value-variant.tex",
        ])
    }

    func testMalformedOperandsAndUnimplementedAlignmentMaterialRemainErrors() throws {
        let cases = [
            ("expl-sequence-left", "negative/malformed-sequence.tex", "Macro prefix does not match"),
            ("expl-sequence-left", "negative/undefined-sequence.tex", "Undefined control sequence"),
            ("expl-sequence-left", "negative/noalign-text.tex", "Unsupported material between alignment rows: X"),
            ("expl-integer-global-set", "negative/overflow.tex", "Integer expression arithmetic overflow"),
            ("expl-integer-global-set", "negative/undefined-expression.tex", "Undefined control sequence"),
        ]
        for (family, name, reason) in cases {
            for profile in [BarenEngineProfile.standard, .dvi] {
                XCTAssertThrowsError(try Baren.compile(entry: "main.tex",
                    files: ["main.tex": input(family, name), "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                                  family + "/" + name + ": " + String(describing: error))
                }
            }
        }
    }
}
