import Foundation
import XCTest
@testable import BarenCore

final class PDFIntegerParameterTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/pdf-settings")
    }

    @discardableResult
    private func frozen(_ name: String, profile: BarenEngineProfile = .standard) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""],
                                              engineProfile: profile).document
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        let cases = expected["cases"] as! [String: [String: Any]]
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, cases[name + ".tex"]!["trace"] as! [String])
        return result
    }

    func testOriginalDefaultsAndPrimitiveIdentityInBothPDFTeXProfiles() throws {
        try frozen("defaults")
        try frozen("defaults", profile: .dvi)
    }

    func testCharacterAliasesAreNotMistakenForOriginalPrimitives() throws {
        try frozen("pdf-primitive-character")
        let source = #"""
        \begingroup\let\pdfcompresslevel=X
        \ifpdfprimitive\pdfcompresslevel\typeout{BAD-PDF}\else\typeout{PDF-NO}\fi\endgroup
        \begingroup\let\relax=X
        \ifpdfprimitive\relax\typeout{BAD-RELAX}\else\typeout{RELAX-NO}\fi\endgroup
        \ifpdfprimitive\pdfcompresslevel\typeout{PDF-RESTORED}\else\typeout{BAD-RESTORE}\fi
        \ifpdfprimitive\pdfoptionpdfminorversion\typeout{OLD-ALIAS-YES}\else\typeout{BAD-ALIAS}\fi
        """#
        for profile in [BarenEngineProfile.standard, .dvi] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile)
            XCTAssertEqual(result.messages, ["PDF-NO", "RELAX-NO", "PDF-RESTORED", "OLD-ALIAS-YES"])
        }
    }

    func testLocalGlobalAndGlobaldefsAssignmentsRestoreTheObservedState() throws {
        try frozen("scope")
    }

    func testSavedAliasesAndAfterassignmentSurvivePublicRedefinitions() throws {
        try frozen("aliases-afterassignment")
    }

    func testDVIParametersPreserveUnclippedValuesAndIntegerArithmetic() throws {
        try frozen("arithmetic")
    }

    func testSettingsAcrossPhysicalPagesRemainIndependentOfPDFOutput() throws {
        XCTAssertEqual(try frozen("shipout").pages.count, 2)
    }

    func testSeparateJobsDoNotShareMutablePDFSettings() throws {
        try frozen("scope")
        try frozen("defaults")
    }

    func testPDFTeXOnlyParametersAreAbsentFromJapaneseProfiles() throws {
        let names = ["pdfcompresslevel", "pdfobjcompresslevel", "pdfmajorversion", "pdfminorversion", "pdfgentounicode", "pdfoptionpdfminorversion"]
        let source = names.map { name in
            "\\ifdefined\\" + name + "\\typeout{UNEXPECTED=" + name + "}\\fi"
        }.joined(separator: "\n") + "\n\\typeout{DONE}"
        for profile in [BarenEngineProfile.pTeX, .upTeX] {
            XCTAssertEqual(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex": source], engineProfile: profile).messages, ["DONE"])
        }
    }

    func testExistingIntegerLimitsRemainExplicitDiagnostics() throws {
        for name in ["overflow", "divide-zero"] {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) { error in
                let diagnostic = error as? EngineDiagnostic
                XCTAssertEqual(diagnostic?.point.file, "main.tex")
                XCTAssertTrue(diagnostic?.reason.contains(name == "overflow" ? "Integer arithmetic overflow" : "Integer division by zero") == true)
            }
        }
    }
}
