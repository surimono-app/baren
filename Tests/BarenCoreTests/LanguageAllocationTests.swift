import Foundation
import XCTest
@testable import BarenCore

final class LanguageAllocationTests: XCTestCase {
    private struct Reference: Decodable {
        struct Observation: Decodable { let trace: [String] }
        let cases: [String: Observation]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/language-allocation")
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
    }

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": try source(name)])
        let frozen = try XCTUnwrap(expected.cases[name + ".tex"])
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-LANG-") }, frozen.trace)
    }

    private func reject(_ name: String, containing diagnostic: String) throws {
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": try source("negative/" + name)])) {
            XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
        }
    }

    func testInitialEnglishItalianAndNoPatternLanguageNumbers() throws { try compare("initial") }
    func testSequentialAllocationAliasAndCharacterMeaning() throws { try compare("allocate-alias") }
    func testAllocationIsGlobalWhileAllocationNumberIsLocal() throws { try compare("group-global") }
    func testNegativeGlobaldefsMakesEveryAllocationAssignmentLocal() throws { try compare("globaldefs-negative") }
    func testPositiveGlobaldefsMakesAllocationNumberGlobal() throws { try compare("globaldefs-positive") }
    func testAfterassignmentObservesEachOriginalAssignmentStage() throws { try compare("afterassignment-stages") }
    func testAfterassignmentCanChangeThePointerBeforeTheBoundsCheck() throws { try compare("afterassignment-mutation") }
    func testReentrantAllocationUsesTheUpdatedSharedPointer() throws { try compare("afterassignment-reentrant") }
    func testFinalAllowedNumberDoesNotCollideWithNoHyphenation() throws { try compare("last-slot") }
    func testExplicitPointerResetCanAllocateZero() throws { try compare("zero-slot") }
    func testAllocatorRedefinitionAndGroupRestorationRemainObservable() throws { try compare("allocator-redefinition") }
    func testExistingCountAndDimensionAllocatorsAreIndependent() throws { try compare("existing-allocation-independent") }
    func testExhaustedLanguageSpaceIsRejected() throws {
        try reject("exhausted", containing: "No room for a new \\language")
    }
    func testNegativePointerUsesTheOriginalCheckBeforeCharacterDefinition() throws {
        try reject("negative-pointer", containing: "No room for a new \\language")
    }
    func testNegativeCharacterCodeIsRejected() throws {
        try reject("negative-character", containing: "Character code outside 0...255")
    }
    func testNonDefinableAllocationTargetIsRejected() throws {
        try reject("invalid-target", containing: "Expected a control sequence")
    }
}
