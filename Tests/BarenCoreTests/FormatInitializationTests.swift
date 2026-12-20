import Foundation
import XCTest
@testable import BarenCore

final class FormatInitializationTests: XCTestCase {
    func testFormatNameMatchesTheLiteralMacroUsedByGraphicsDrivers() throws {
        let source = #"""
        \def\expected{LaTeX2e}
        \ifx\fmtname\expected\typeout{FORMAT:yes}\else\typeout{FORMAT:no}\fi
        \documentclass{baren}
        \begin{document}\fmtname\end{document}
        """#
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertTrue(output.messages.contains("FORMAT:yes"))
        XCTAssertEqual(output.pages.flatMap(\.runs).map(\.text).joined(), "LaTeX2e")
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/format-initialization")
    }

    private func compare(_ name: String, externalClass: Bool = false) throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#,
                                  with: externalClass ? #"\documentclass{formatprobe}"# : #"\documentclass{baren}"#)
        let package = try String(contentsOf: fixtures.appendingPathComponent("format-probe.sty"), encoding: .utf8)
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source, "format-probe.sty": package,
            "formatprobe.cls": #"\ProvidesClass{formatprobe}\LoadClass{baren}"#],
                                         fontProfile: .computerModern)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-") },
                       cases[name + ".tex"]?["trace"] as? [String], name)
    }

    func testDefinitionsExposeOriginalExpandableMeanings() throws { try compare("definition-snapshots") }
    func testDefinedReservedAndRelaxNamesUseTheCurrentErrorMacro() throws { try compare("definition-branches") }
    func testAliasesRetainTheirMeaningAndLocalChangesRestore() throws { try compare("definition-scope") }
    func testAssignmentsInvokeHooksAndRetainStringCategories() throws { try compare("definition-hooks") }
    func testPackageCanSaveReplaceAndRestoreTheOriginalError() throws { try compare("package-restore") }
    func testRenewalValidatorRestoresTheOrdinaryValidator() throws { try compare("renew-validator") }
    func testErrorMessageAndHelpRemainOriginalTokenLists() throws { try compare("error-payload") }
    func testRestorecrPreservesItsOriginalBodyAliasesAndAssignmentScope() throws { try compare("restorecr") }
    func testGraphicsControlCharacterLimitUsesTheOriginalCharacterConstant() throws {
        try compare("allocation-constant", externalClass: true)
    }
    func testKernelReferenceStepPreservesCounterSocketsWithoutCreatingTargets() throws {
        try compare("kernel-refstepcounter")
    }

    func testOriginalErrorsAreNotSilentlyAccepted() throws {
        let names = ["already-defined": "alreadyUsed", "reserved-end": "endReserved",
                     "reserved-relax": "relax", "saved-error": "savedName"]
        for (fixture, name) in names {
            let source = try ArticleFixture.compactSource(at: fixtures.appendingPathComponent("negative/" + fixture + ".tex"))
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source])) { error in
                let message = String(describing: error)
                XCTAssertTrue(message.contains("LaTeX error: Command \\" + name + " already defined."), message)
            }
        }
    }
}
