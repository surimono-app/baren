import Foundation
import XCTest
@testable import BarenCore

final class OptionDispatcherTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable {
            let referenceTrace: [String]
            let nativeDiagnostic: String?
        }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/option-dispatch")
        let expected = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let reference = try XCTUnwrap(expected.cases[name])
        let directory = fixtures.appendingPathComponent(name)
        var files: [String: String] = [:]
        for filename in ["main.tex", "probe.sty", "dep.sty"] {
            files[filename] = try String(contentsOf: directory.appendingPathComponent(filename), encoding: .utf8)
        }
        // The unit test uses the built-in page profile. The standalone verifier
        // reads these same inputs unchanged, including the original article.
        files["main.tex"] = files["main.tex"]?.replacingOccurrences(of: "{article}", with: "{baren}")
        if let diagnostic = reference.nativeDiagnostic {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files)) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), String(describing: $0))
            }
        } else {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("DISPATCH:") }, reference.referenceTrace)
        }
    }

    func testOriginalDispatcherStateBeforeDuringAndAfterOptions() throws { try compare("normal-state") }
    func testKOMAStyleManualRestoreAllowsDependency() throws { try compare("manual-restore") }
    func testCopiedAndIndirectAliasesRestoreNormalMeaning() throws { try compare("alias-restore") }
    func testLocalDeclareOptionRestoresNormalMeaningAtGroupEnd() throws { try compare("declare-local") }
    func testLocalRestoreReturnsToBlockedMeaning() throws { try compare("restore-local-state") }
    func testLocalProcessOptionsReturnsToBlockedMeaning() throws { try compare("process-local-state") }
    func testGlobalRestoreSurvivesGroupEnd() throws { try compare("restore-global") }
    func testSavedNormalMeaningSurvivesPublicMarkerRedefinition() throws { try compare("saved-normal") }
    func testDeclareOptionAssignmentHookObservesBlockedMeaning() throws { try compare("afterassignment") }
    func testProcessOptionsAssignmentHookRunsBeforeDispatcherRestore() throws { try compare("process-afterassignment") }
    func testProcessOptionsAssignmentHookRunsBeforeSourceStarIsTokenized() throws { try compare("process-star-tokenization") }
    func testProcessOptionsHookSeesTheOriginalKernelContinuationToken() throws { try compare("process-hook-continuation") }
    func testHandlerAssignmentConsumesItsHookBeforeNativeCleanup() throws { try compare("handler-consumed-hook") }
    func testStarAliasUsesOriginalMeaningInsteadOfItsControlSequenceName() throws { try compare("process-meaning-star") }
    func testPendingHookBeforeNativeStarSelectionIsExplicitlyUnsupported() throws { try compare("process-pending-star-hook") }

    func testSpaceAliasCannotMatchTheOriginalLiteralSpaceDelimiter() {
        // Original LaTeX 2024-11-01 rejects this alias at @xifnch's literal
        // space delimiter, even though its preceding ifx recognizes a space.
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: [
            "main.tex": #"\documentclass{baren}\usepackage{probe}\begin{document}X\end{document}"#,
            "probe.sty": #"\def\:{\let\optspace= }\: \ProcessOptions\optspace*"#
        ])) { error in
            XCTAssertTrue(String(describing: error).contains("literal space delimiter"), String(describing: error))
        }
    }

    func testUnprocessedOptionsRejectDependency() throws { try compare("blocked-package") }
    func testOptionCallbackStillRejectsDependency() throws { try compare("blocked-handler") }
    func testLocalRestoreDoesNotPermitDependencyAfterGroupEnd() throws { try compare("blocked-local-restore") }
    func testRedeclarationReinstatesDependencyRestriction() throws { try compare("blocked-redeclare") }
    func testLocalProcessingDoesNotPermitDependencyAfterGroupEnd() throws { try compare("blocked-local-process") }
    func testSavedBadMeaningSurvivesPublicMarkerRedefinition() throws { try compare("bad-marker-redefined") }

    func testUnknownDispatcherDoesNotSilentlyUseNativeLoader() throws { try compare("unknown-dispatch") }
    func testMutatingSavedDispatcherDoesNotBypassMeaningCheck() throws { try compare("unknown-saved-dispatch") }
    func testHandlerCleanupDoesNotDeferAnUnsupportedAssignmentHook() throws { try compare("handler-afterassignment") }
    func testWildcardCleanupDoesNotDeferAnUnsupportedAssignmentHook() throws { try compare("wildcard-afterassignment") }

    func testInstalledKernelMeaningIsIndependentAcrossJobs() throws {
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "first.tex", files: [
            "first.tex": #"\documentclass{baren}\makeatletter\def\@@fileswith@pti@ns#1[#2]#3[#4]{}\let\@fileswith@pti@ns\@@fileswith@pti@ns\RequirePackage{dep}"#,
            "dep.sty": ""
        ])) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported class/package option dispatcher redefinition"))
        }
        try compare("normal-state")
    }
}
