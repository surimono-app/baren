import Foundation
import XCTest
@testable import BarenCore

final class ExplMessageInfoTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String]; let logFragments: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-message-info")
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
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input(name), "probe.cls": ""], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-INFO-TRACE:") },
                           expected.trace, name)
            let fragments = (result.auxiliary.logOnly ?? []).flatMap { $0.components(separatedBy: .newlines) }
                .compactMap { line -> String? in
                    guard let marker = line.range(of: "BAREN-INFO:") else { return nil }
                    return String(line[marker.lowerBound...]).trimmingCharacters(in: .whitespaces)
                }
            XCTAssertEqual(fragments, expected.logFragments, name)
            XCTAssertFalse(result.document.messages.contains { $0.contains("BAREN-INFO:") }, name)
        }
    }

    func testLiteralExpandedProtectedAndOmittedLogArguments() throws { try compare("log-arguments.tex") }
    func testCurrentCatalogAndLocalTemplateScope() throws { try compare("catalog-scope.tex") }
    func testProtectedAndSavedCallsUseCurrentBase() throws { try compare("protected-and-aliases.tex") }

    func testModuleHierarchyIncludesThePathButNotTheMessageLeaf() throws {
        try compare("module-hierarchy.tex")
    }

    func testModuleOverridesAreLocalAndUseTheLiveRoute() throws {
        try compare("module-scope.tex")
    }

    func testHidingInfoDoesNotBypassLookupOrExpandedArguments() throws {
        try rejectModuleCases([
            ("hidden-unknown.tex", "Unknown message 'missing' for module 'probe'"),
            ("hidden-expanded.tex", #"Undefined control sequence \UnknownHiddenArgument"#)
        ])
    }

    func testUnsupportedRedirectionClassAndTargetRemainErrors() throws {
        try rejectModuleCases([
            ("unsupported-module-target.tex", "Unsupported expl3 message redirection target"),
            ("unsupported-module-class.tex", "Unsupported expl3 message redirection class")
        ])
    }

    private func rejectModuleCases(_ cases: [(String, String)]) throws {
        for (name, reason) in cases {
            let text = try input(name)
            for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
                XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                    files: ["main.tex": text, "probe.cls": ""], engineProfile: profile)) { error in
                    XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
                }
            }
        }
    }

    func testUnknownMessageRemainsAnError() throws {
        for profile in [BarenEngineProfile.standard, .dvi, .pdfTeX] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": input("unknown-message.tex"), "probe.cls": ""], engineProfile: profile)) { error in
                XCTAssertTrue(String(describing: error).contains("Unknown message 'missing' for module 'probe'"))
            }
        }
    }

    func testPerNameRedirectionRemainsAnExplicitUnsupportedBoundary() throws {
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex",
            files: ["main.tex": input("unsupported-redirection.tex"), "probe.cls": ""])) { error in
            XCTAssertTrue(String(describing: error).contains("msg_redirect_name:nnn"))
        }
    }
}
