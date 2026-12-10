import Foundation
import XCTest
@testable import BarenCore

final class NFSSTokenIdentityTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-token-identity")
    }

    private func compile(_ name: String) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let initial = #"\def\normalsize{\fontsize{10}{12}\selectfont}\def\small{\fontsize{9}{11}\selectfont}\normalsize"#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern)
    }

    private func compare(_ name: String) throws {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0, name)
        let document = try compile(name)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-NFSS-TOKENS:") }, row.trace, name)
    }

    func testFamilyDeclarationsKeepExpandedDefaultTokensAndLocalScope() throws {
        try compare("family-declarations.tex")
    }

    func testDirectAndNestedFamilyRequestsKeepTokenIdentity() throws {
        try compare("family-request.tex")
    }

    func testUnexpandedFamilyControlCanBeDefinedBeforePhysicalSelection() throws {
        try compare("deferred-family.tex")
    }

    func testUserSuppliedOtherCategoryLettersRemainDistinct() throws {
        try compare("family-other-catcodes.tex")
    }

    func testFamilyHookSeesTheRequestedTokensBeforeSelection() throws {
        try compare("family-hook.tex")
    }

    func testNormalFontRestoresAllDefaultTokenLists() throws {
        try compare("normal-defaults.tex")
    }

    func testEncodingUpdateUsesActualTokenIdentity() throws {
        try compare("encoding-request.tex")
    }

    func testPhysicalFaceSelectionDoesNotRewriteLogicalRequests() throws {
        try compare("physical-selection.tex")
    }

    func testPackageStylePunctuationDispatchSelectsTheActualTypewriterSlots() throws {
        try compare("punctuation-dispatch.tex")
        let document = try compile("punctuation-dispatch.tex")
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertFalse(body.isEmpty)
        XCTAssertTrue(body.allSatisfy { $0.texFont == "cmtt9" })
        XCTAssertTrue(body.contains { $0.texSlot == 42 })
        XCTAssertTrue(body.contains { $0.texSlot == 95 })
        XCTAssertTrue(body.contains { $0.texSlot == 123 })
        XCTAssertTrue(body.contains { $0.texSlot == 125 })
    }

    func testUnsupportedCompanionFontIsStillRejected() throws {
        let source = #"\documentclass{baren}\begin{document}\ttfamily\textasteriskcentered\end{document}"#
        XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)) {
            XCTAssertTrue(String(describing: $0).contains("Encoded text symbols in this NFSS family are unsupported"))
        }
    }

    func testExistingNonfamilyNoexpandBoundaryIsNotExpandedASecondTime() throws {
        for (command, value) in [("fontencoding", "OT1"), ("fontseries", "m"), ("fontshape", "n")] {
            let source = #"\def\requested{"# + value + #"}\"# + command + #"{\noexpand\requested}"#
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern), command) {
                XCTAssertTrue(String(describing: $0).contains(#"Expected text, found \requested"#), "\(command): \($0)")
            }
        }
    }

    func testFamilyEdefRejectsInvalidParameterTokensBeforeSelection() throws {
        for source in [#"\fontfamily{#}\fontfamily{cmr}"#,
                       #"\fontfamily{#1}\fontfamily{cmr}"#,
                       #"\def\familydefault{##}\normalfont"#] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("parameter"), "\(source): \($0)")
            }
        }
    }
}
