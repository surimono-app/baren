import Foundation
import XCTest
@testable import BarenCore

final class ExplQuarkTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-quarks")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-QUARK:") },
                           expected.trace, name)
        }
    }

    func testGlobalSelfReferenceAndScanIdentity() throws { try compare("construction.tex") }
    func testLocalRestorationAndNegativeGlobaldefs() throws { try compare("local-restoration.tex") }
    func testNonexpandingMeaningAndTokenComparisons() throws { try compare("nonexpanding-comparison.tex") }
    func testValueOneStepAndNamedVariants() throws { try compare("variants.tex") }
    func testRecursionStopsCallbacksAndAliases() throws { try compare("recursion.tex") }
    func testTokenDelimitersIgnoreNestedGroups() throws { try compare("delimiters.tex") }
    func testProtectedConstructionAndSavedDefinitionPrimitive() throws { try compare("protected-construction.tex") }
    func testAssignmentHookRunsAtOriginalAssignment() throws { try compare("afterassignment.tex") }
    func testScanRegistryUsesTokenIdentityAndTopLevelMatching() throws { try compare("scan-registry.tex") }
    func testPinnedKernelScanRegistry() throws { try compare("pinned-registry.tex") }
    func testConstructionUsesSavedPredicatesAndDefinitionPrimitives() throws {
        try compare("rebound-ifdefined.tex")
        try compare("rebound-ifx.tex")
        try compare("rebound-def-scan.tex")
    }

    func testInvalidRedefinitionsAndMissingTerminatorRemainErrors() throws {
        let boundaries = [
            "negative/duplicate-quark.tex": "Control sequence already defined",
            "negative/defined-scan.tex": "Control sequence already defined",
            "negative/duplicate-scan.tex": "Scan mark",
            "negative/reused-scan-name.tex": "Scan mark",
            "negative/kernel-scan-name.tex": "Scan mark",
            "negative/missing-recursion-stop.tex": "Unexpected end of input while reading delimited macro argument",
            "negative/protected-undefined-target.tex": "Undefined control sequence"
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
