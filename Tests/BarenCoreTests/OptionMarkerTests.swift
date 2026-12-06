import Foundation
import XCTest
@testable import BarenCore

final class OptionMarkerTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable {
            let referenceTrace: [String]
            let nativeDiagnostic: String?
        }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/option-markers")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let reference = try XCTUnwrap(expected.cases[name])
        let directory = fixtures.appendingPathComponent(name)
        var files: [String: String] = [:]
        let entries = try XCTUnwrap(FileManager.default.enumerator(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey]))
        for case let file as URL in entries {
            guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let path = String(file.path.dropFirst(directory.path.count + 1))
            files[path] = try String(contentsOf: file, encoding: .utf8)
                .replacingOccurrences(of: "{article}", with: "{baren}")
        }
        // The external verifier keeps the original article and compares DVI.
        // This test isolates file state using the built-in page profile.
        if let diagnostic = reference.nativeDiagnostic {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files)) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        } else {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("MARK:") }, reference.referenceTrace)
        }
    }
    func testAfterHookCleanup() throws { try compare("after-hook-cleanup") }
    func testAfterHookAssignmentBoundary() throws { try compare("after-hook-assignment-boundary") }
    func testBodyMarkerOverwritten() throws { try compare("body-marker-overwritten") }
    func testClassPackageSameBasename() throws { try compare("class-package-same-basename") }
    func testClassUnprocessedDoesNotError() throws { try compare("class-unprocessed-does-not-error") }
    func testCustomAliasCaptured() throws { try compare("custom-alias-captured") }
    func testCustomMarkerAssignmentHook() throws { try compare("custom-marker-assignment-hook") }
    func testCustomMarkerExecuted() throws { try compare("custom-marker-executed") }
    func testDefaultMarkerCaptured() throws { try compare("default-marker-captured") }
    func testDefaultMarkerRedefined() throws { try compare("default-marker-redefined") }
    func testEmptyMarkerExecuted() throws { try compare("empty-marker-executed") }
    func testEndHookAssignmentHook() throws { try compare("end-hook-assignment-hook") }
    func testFileEndAssignmentHook() throws { try compare("file-end-assignment-hook") }
    func testForwardMarkerOverridden() throws { try compare("forward-marker-overridden") }
    func testForwardRegistersEndHook() throws { try compare("forward-registers-end-hook") }
    func testGlobalMarkerSurvives() throws { try compare("global-marker-survives") }
    func testLegacyConsumedOnce() throws { try compare("legacy-consumed-once") }
    func testLegacySkipsCustom() throws { try compare("legacy-skips-custom") }
    func testLocalMarkerRestored() throws { try compare("local-marker-restored") }
    func testNamedRelax() throws { try compare("named-relax") }
    func testNestedBothHandled() throws { try compare("nested-both-handled") }
    func testNestedChildOnly() throws { try compare("nested-child-only") }
    func testPackageRecordLiveAtEnd() throws { try compare("package-record-live-at-end") }
    func testProcessHookErased() throws { try compare("process-hook-erased") }
    func testProcessMarkerOverridden() throws { try compare("process-marker-overridden") }
    func testProcessRegistersEndHook() throws { try compare("process-registers-end-hook") }
    func testSiblingDoesNotInherit() throws { try compare("sibling-does-not-inherit") }
    func testWrongExtension() throws { try compare("wrong-extension") }
    func testSubdirectoryUnprocessed() throws { try compare("subdir-unprocessed") }
    func testSubdirectoryProcessed() throws { try compare("subdir-processed") }
    func testSubdirectoryPassedBasename() throws { try compare("subdir-pass-basename") }
    func testSubdirectoryPassedFullPath() throws { try compare("subdir-pass-full") }
    func testSubdirectoryPassedOptionsMerge() throws { try compare("subdir-pass-merge") }
    func testSubdirectorySameBasenameSkipsSecondPath() throws { try compare("subdir-same-basename-skip") }
    func testSubdirectorySameBasenameOptionClash() throws { try compare("subdir-same-basename-clash") }
    func testSubdirectoryNestedContextRestored() throws { try compare("subdir-nested") }
    func testSubdirectoryNestedUnprocessed() throws { try compare("subdir-nested-unprocessed") }
    func testSubdirectoryNestedSameBasename() throws { try compare("subdir-nested-same-basename") }
    func testSubdirectoryClassPackageSameBasename() throws { try compare("subdir-class-package") }
    func testSubdirectoryWithOptionsKeepsLiteralTarget() throws { try compare("subdir-with-options-literal") }
    func testSubdirectoryKeyReloadKeepsBasenameIdentity() throws { try compare("subdir-key-reload") }
    func testSubdirectoryKeyPassBasename() throws { try compare("subdir-key-pass-basename") }
    func testSubdirectoryKeyPassFullPath() throws { try compare("subdir-key-pass-full") }
}
