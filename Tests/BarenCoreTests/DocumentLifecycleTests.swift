import Foundation
import XCTest
@testable import BarenCore

final class DocumentLifecycleTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/document-lifecycle")
    }

    private func compare(_ name: String) throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let package = try String(contentsOf: fixtures.appendingPathComponent("lifecycle-probe.sty"), encoding: .utf8)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "lifecycle-probe.sty": package],
                                         fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") },
                       cases[name + ".tex"]?["trace"] as? [String], name)
    }

    func testEntryWrappersAndHooksUseOriginalOrder() throws { try compare("wrapper-order") }
    func testEntryAppendCanEmitMaterialBeforeTheBody() throws { try compare("wrapper-material") }
    func testEntryAliasAndLocalRedefinitionRetainTheirMeanings() throws { try compare("saved-entry") }
    func testSavedEntryMayRunDirectlyWithoutEnvironmentHooks() throws { try compare("direct-entry") }
    func testEndWrapperPreservesShipoutAndAuxHookScopes() throws { try compare("end-wrapper-order") }
    func testSavedEndTerminatesBeforeAppendedTokens() throws { try compare("direct-end") }
    func testPackageMayWrapBothEntryAndEnd() throws { try compare("package-wrapper") }
    func testEnvironmentHooksMayDefineAndWrapTheEntry() throws { try compare("hook-replacement") }
    func testOriginalEntryConsumesFollowingSpaces() throws { try compare("entry-ignorespaces") }
    func testAppendedMaterialRetainsItsFollowingSpace() throws { try compare("appended-tail-spaces") }
    func testReplacementEntryCanReadACallerArgument() throws { try compare("entry-argument") }

    func testInvalidLifecycleReplacementsStillDiagnose() throws {
        let expected = [
            "entry-replaced-empty": "Text before begin of document",
            "entry-undefined": "Undefined document entry macro",
            "entry-twice": "Command can be used only in the preamble",
            "end-nested-environment": "Unclosed environment: probeenv",
            "end-replaced-empty": "Document end macro returned without terminating document"
        ]
        for (name, diagnostic) in expected {
            let source = try String(contentsOf: fixtures.appendingPathComponent("negative/" + name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }
}
