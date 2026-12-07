import Foundation
import XCTest
@testable import BarenCore

final class PreloadedTypewriterTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/preloaded-typewriter")
    }

    private func compile(_ name: String, engine: BarenEngineProfile = .standard) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let shadow = try String(contentsOf: fixtures.appendingPathComponent("ot1cmtt.fd"), encoding: .utf8)
        // Keep article's first counter and ordinary page-style initialization
        // when replacing the remaining class declarations with this font probe.
        let initial = #"\newcounter{part}\pagestyle{plain}"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial, "ot1cmtt.fd": shadow],
                                 fontProfile: .computerModern, engineProfile: engine)
    }

    private func compare(_ name: String) throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let expected = try XCTUnwrap(reference.cases[name])
        XCTAssertEqual(expected.exit, 0, name)
        for profile in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let document = try compile(name, engine: profile)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-TT:") }, expected.trace, name)
        }
    }

    func testOriginalPreloadedFamilyAndShapesAreObservable() throws { try compare("definitions.tex") }
    func testSizesAndHyphenCharactersMatchTheOriginalFormat() throws { try compare("sizes.tex") }
    func testShapeCanBeReplacedWithoutRedeclaringTheFamily() throws { try compare("redeclare.tex") }
    func testShapeDeclarationIsGlobalAndSelectionRemainsLocal() throws { try compare("scope.tex") }
    func testLoadedFontInstanceRetainsItsOriginalShape() throws { try compare("cache.tex") }
    func testBoldSubstitutionsKeepTheTypewriterHyphenRule() throws { try compare("substitution.tex") }
    func testFamilySetupCanStillBeReplaced() throws { try compare("setup.tex") }
    func testHyphenInspectionUsesTheSelectedPhysicalFont() throws { try compare("hyphen-inspection.tex") }
    func testHyphenSettingsAreGlobalPerPhysicalFontAndSize() throws { try compare("hyphen-shared.tex") }
    func testEmptyFamilySetupRetainsTheLoadedHyphenCharacter() throws { try compare("empty-family-setup.tex") }
    func testSkewOnlySetupDoesNotResetTheLoadedHyphenCharacter() throws { try compare("skew-only-family-setup.tex") }
    func testDocumentEntryRestoresTheDefaultFontWithTheOriginalHookCount() throws {
        try compare("document-font-reset.tex")
        let document = try compile("empty-family-setup.tex")
        XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.texFont), ["cmr10"])
    }
    func testDocumentEntryUsesChangedFontDefaultsWithTheOriginalHookCount() throws {
        try compare("document-font-defaults.tex")
        let document = try compile("document-font-defaults.tex")
        XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.texFont), ["cmtt10"])
    }
    func testRunningHeadUsesTheParentsPhysicalFontState() throws {
        try compare("header-font-state.tex")
        for profile in [BarenEngineProfile.standard, .dvi, .pTeX, .upTeX] {
            let document = try compile("header-font-state.tex", engine: profile)
            XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "header" }.map(\.text).joined(), "H:-11")
            XCTAssertEqual(document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.text).joined(), "B:-1")
        }
    }
    func testRunningHeadFontLoadUpdatesTheSameJob() throws { try compare("header-font-mutation.tex") }
    func testRunningHeadFontLoadChangesSubsequentBodyHyphenation() throws {
        try compare("header-hyphen-render.tex")
        let document = try compile("header-hyphen-render.tex")
        let page = try XCTUnwrap(document.pages.last)
        let body = page.runs.filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text).joined(), "ABC-DEF")
        XCTAssertEqual(Set(body.map(\.ySP)).count, 2)
    }
    func testCachedFontUsesThePhysicalHyphenCharacterForRendering() throws {
        try compare("cached-hyphen-render.tex")
        let document = try compile("cached-hyphen-render.tex")
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.map(\.text).joined(), "ABC-DEF")
        XCTAssertEqual(Set(body.map(\.ySP)).count, 2)
    }

    func testPreloadedFamilyDoesNotReadAShadowDefinitionFile() throws {
        let document = try compile("shadow.tex")
        XCTAssertTrue(document.pages.flatMap(\.runs).contains { $0.texFont == "cmtt10" && $0.text == "X" })
    }

    func testKernelMetadataIsIndependentBetweenJobs() throws {
        _ = try compile("redeclare.tex")
        let document = try compile("shadow.tex")
        XCTAssertTrue(document.pages.flatMap(\.runs).contains { $0.texFont == "cmtt10" && $0.text == "X" })
        _ = try compile("header-font-mutation.tex")
        try compare("hyphen-inspection.tex")
    }

    func testUnknownFamilyStillRequiresADeclaration() {
        XCTAssertThrowsError(try compile("negative/unknown-family.tex")) { error in
            XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Unknown font family: OT1+barenunknown") == true)
        }
    }

    func testDeclaringAnOriginalShapeDoesNotClaimUnsupportedFontOutlines() throws {
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for (name, font) in [("unsupported/italic.tex", "cmitt10"), ("unsupported/sc.tex", "cmtcsc10")] {
            XCTAssertEqual(reference.cases[name]?.exit, 0, name)
            XCTAssertThrowsError(try compile(name)) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Missing stock TFM: " + font) == true,
                              String(describing: error))
            }
        }
    }
}
