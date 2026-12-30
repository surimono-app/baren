import Foundation
import XCTest
@testable import BarenCore

final class ExplEExpansionTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-e-expansion")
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
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-E:") }, expected.trace, name)
        }
    }

    func testNestedAndEmptyFullExpansion() throws { try compare("expansion.tex") }
    func testParametersAndLongArgumentsDifferFromXExpansion() throws { try compare("parameters.tex") }
    func testProtectedAndNoexpandTokensKeepTheirExpansionRules() throws { try compare("protected.tex") }
    func testExpansionDoesNotConsumeAnAssignmentHookOrWriteTheTemporaryList() throws { try compare("assignment-order.tex") }
    func testSavedExpandedPrimitiveSurvivesPublicRedefinition() throws { try compare("saved-primitive.tex") }
    func testGlobalPrefixReachesTheExpandedDefinition() throws { try compare("prefix.tex") }

    func testPrefixAfterRelaxReachesFirstSyntaxRestorationAssignment() throws {
        // The frozen original exits successfully despite the historical filename.
        try compare("negative/invalid-prefix.tex")
    }

    func testUndefinedExpansionAndPrefixBeforeANonAssignmentRemainErrors() throws {
        let boundaries = [
            try input("negative/undefined.tex"): "Undefined control sequence",
            #"\documentclass{probe}\ExplSyntaxOn\global\use:e{\relax}\message{unreachable}"#:
                "Invalid assignment after global prefix"
        ]
        for (source, reason) in boundaries.sorted(by: { $0.key < $1.key }) {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": source, "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true,
                              source + ": " + String(describing: error))
            }
        }
    }
}
