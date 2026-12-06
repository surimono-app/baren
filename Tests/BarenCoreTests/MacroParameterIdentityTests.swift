import Foundation
import XCTest
@testable import BarenCore

final class MacroParameterIdentityTests: XCTestCase {
    private func frozen(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/macro-parameter-identity")
        let input = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let result = try Baren.compile(entry: "main.tex", files: ["main.tex": input, "probe.cls": ""])
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: [String: Any]]
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, expected[name]!["trace"] as! [String])
        XCTAssertEqual(result.pages.count, 1)
    }

    func testFixedPreviousDifferenceMatchesDeclarationAndReplacementTokenIdentity() throws {
        try frozen("declarations")
    }

    func testEachDeclarationKeepsItsMarkerAndMeaningUsesTheLastOneForReplacementArguments() throws {
        try frozen("mixed-markers")
    }

    func testPrefixesDelimitersAndTrailingBraceDelimiterKeepTheirMeaning() throws {
        try frozen("delimiters")
    }

    func testExpandedDefinitionsDistinguishArgumentReferencesFromUnexpandedLiteralPairs() throws {
        try frozen("expanded")
    }

    func testNestedDefinitionsKeepLiteralMarkerCharacters() throws {
        try frozen("nested-and-literals")
    }

    func testExplFunctionsAndExplicitConditionalDeclarationsKeepTheirMarkers() throws {
        try frozen("expl-functions")
    }

    func testSavedAliasesAndLocalRestorationPreserveTheDeclaredMarkers() throws {
        try frozen("aliases-and-scope")
    }
}
