import Foundation
import XCTest
@testable import BarenCore

final class RawClassOptionTests: XCTestCase {
    private struct Reference: Decodable {
        struct Observation: Decodable { let trace: [String] }
        let cases: [String: Observation]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/raw-class-options")
    }

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let directory = fixtures.appendingPathComponent(name)
        var files: [String: String] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            files[file.lastPathComponent] = try String(contentsOf: file, encoding: .utf8)
        }
        // This unit test observes the option token protocol, independently of
        // the installed TeX tree. The CLI verifier uses the unchanged fixture
        // with the full pinned article class and compares its original DVI.
        files["article.cls"] = #"""
        \ProvidesClass{article}[2024/06/29 Raw-option unit-test base class]
        \DeclareOption*{}\ProcessOptions\relax
        """#
        let output = try Baren.compile(entry: "main.tex", files: files)
        let trace = output.messages.filter { $0.hasPrefix("RAW-CLASS:") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        XCTAssertEqual(trace, try XCTUnwrap(expected.cases[name]).trace)
    }

    func testOmittedOptionsPublishAnEmptyMacroAfterInitialRelax() throws { try compare("omitted") }
    func testExplicitEmptyOptionsPublishAnEmptyMacro() throws { try compare("empty") }
    func testRawSpacesBracesAndNestedCommasSurviveDispatchNormalization() throws { try compare("spaces-braces") }
    func testRawMacroTokensRemainUnexpandedUntilRead() throws { try compare("unexpanded") }
    func testLoadingABaseClassDoesNotReplaceTheDocumentClassOptions() throws { try compare("base-class") }
    func testClassLoadingInAGroupRemainsAnError() throws {
        let source = try String(contentsOf: fixtures.appendingPathComponent("group-rejected/main.tex"), encoding: .utf8)
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) {
            XCTAssertTrue(String(describing: $0).contains("Class and package loading requires the top-level preamble"),
                          String(describing: $0))
        }
    }
}
