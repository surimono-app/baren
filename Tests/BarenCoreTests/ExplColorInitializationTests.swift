import Foundation
import XCTest
@testable import BarenCore

final class ExplColorInitializationTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/expl-color-initialization")

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: "{article}", with: "{baren}")
    }

    private func expected(_ name: String) throws -> [String] {
        var cases: [String: [String: Any]] = [:]
        for filename in ["expected.json", "backend-hook-expected.json"] {
            let data = try Data(contentsOf: fixtures.appendingPathComponent(filename))
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let records = try XCTUnwrap(document["cases"] as? [String: [String: Any]])
            for (key, record) in records {
                XCTAssertNil(cases[key], "Duplicate expectation for " + key)
                cases[key] = record
            }
        }
        return try XCTUnwrap(cases[name]?["trace"] as? [String])
    }

    private func files(_ name: String, withBackend: Bool = false) throws -> [String: String] {
        var result = ["main.tex": try source(name)]
        for child in ["input-stop-child.tex", "input-stop-expanded-child.tex", "input-stop-pending-child.tex",
                      "input-eof-pending-child.tex", "input-stop-consumed-child.tex", "child.tex"] {
            result[child] = try String(contentsOf: fixtures.appendingPathComponent(child), encoding: .utf8)
        }
        if withBackend {
            // The unchanged source is pinned by the independent verifier.
            result["l3backend-dvips.def"] = try String(
                contentsOf: fixtures.appendingPathComponent("l3backend-dvips.def"), encoding: .utf8)
        }
        return result
    }

    func testFinalFormatColorStateAndAllocationCursor() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("initial-state.tex"))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("initial-state.tex"))
    }

    func testModelIsAnIntegerRegisterWithLocalGlobalAndDeferredReferences() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("register-scope.tex"))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("register-scope.tex"))
    }

    func testInitialScratchTokenListsAreEmptyUnprotectedMacros() throws {
        let name = "scratch-token-list-initialization.tex"
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name))
    }

    func testEngineProfilesUseTheirOwnFormatRegistersAndPreserveGroupScopes() throws {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("japanese-registers.json"))
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let profiles = try XCTUnwrap(document["profiles"] as? [String: [String: [String: Any]]])
        for (profile, reference) in [(BarenEngineProfile.standard, "pdflatex"), (.dvi, "pdflatex"),
                                     (.pTeX, "platex"), (.upTeX, "uplatex")] {
            for name in ["engine-registers.tex", "register-scope.tex"] {
                let trace = reference == "pdflatex" ? try expected(name)
                    : try XCTUnwrap(profiles[reference]?[name]?["trace"] as? [String])
                let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name), engineProfile: profile)
                XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, trace,
                               "\(profile): \(name)")
            }
        }
    }

    func testActualDvipsExpandedDefinitionsPreserveTheLiveRegister() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("backend-definition.tex", withBackend: true))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("backend-definition.tex"))
    }

    func testComputedNameDefinitionKeepsUnexpandedBodyAndLiveBaseCommand() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("named-unexpanded-definition.tex"))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("named-unexpanded-definition.tex"))
    }

    func testExplFileStopKeepsTheCurrentLineAndReturnsToTheCaller() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("file-input-stop.tex"))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("file-input-stop.tex"))
    }

    func testNamedValueVariantsPreserveTokensRegistersScopesAndProtection() throws {
        for name in ["variant-v-declared-values.tex", "variant-v-declared-scope.tex"] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name))
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name), name)
        }
    }

    func testNamedValuesReadPredefinedScratchRegisters() throws {
        // The fixture's unsupported category records the original gap.
        // Use the unchanged reference trace to check current behavior.
        let name = "variant-v-values.tex"
        let trace = try expected(name)
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name), engineProfile: profile)
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, trace, profile.rawValue)
        }
    }

    func testPredefinedStringVariantAndCommaListScopeMatchFrozenOriginal() throws {
        let name = "variant-v-scope.tex"
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name))
    }

    func testMacroExpandedFilenameKeepsPrimitiveInputReturnSemantics() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("input-expanded-name.tex"))
        let trace = result.messages.filter { message in
            ["BEFORE=", "CHECK=", "AFTER="].contains(where: { message.hasPrefix($0) })
        }
        XCTAssertEqual(trace, try expected("input-expanded-name.tex"))
    }

    func testNamedValueVariantRejectsUndefinedVariables() throws {
        XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files("variant-v-undefined.tex"))) { error in
            XCTAssertTrue(String(describing: error).contains("Expected an internal integer, dimension, glue or token register"))
        }
    }

    func testPendingAssignmentAtLaTeXInputReturnIsExplicitlyUnsupported() throws {
        for name in ["file-input-stop-pending.tex", "file-input-eof-pending.tex"] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files(name))) { error in
                XCTAssertTrue(String(describing: error).contains("Pending afterassignment at a LaTeX input return boundary is unsupported"))
            }
        }
    }

    func testPrimitiveInputAndSameLineAssignmentRemainAvailable() throws {
        for name in ["file-input-primitive-pending.tex", "file-input-stop-consumed.tex"] {
            let result = try TeXEngine.evaluate(entry: "main.tex", files: files(name))
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name))
        }
    }

    func testActualDvipsFillAndResetExecuteWithHeaderDisabled() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("backend-fill.tex", withBackend: true))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("backend-fill.tex"))
    }

    func testBackendRetainsSavedPrimitiveWhenPublicSpecialChanges() throws {
        let result = try TeXEngine.evaluate(entry: "main.tex", files: files("backend-saved-special.tex", withBackend: true))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected("backend-saved-special.tex"))
    }

    func testInitializedColorVariablesCannotBeRedeclared() throws {
        for name in ["redeclare-model.tex", "redeclare-colorants.tex", "redeclare-named.tex"] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: files(name))) { error in
                XCTAssertTrue(String(describing: error).contains("already defined"), "\(name): \(error)")
            }
        }
    }

    func testEmptyFirstpageHookAndLateRegistrationMatchOriginalLifecycle() throws {
        for name in ["firstpage-empty.tex", "firstpage-late-registration.tex"] {
            let result = try Baren.compile(entry: "main.tex", files: files(name))
            XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name))
        }
    }

    func testFirstPhysicalPageGuardChecksPermanentAndNextUseCodeRegardlessOfPageNumber() throws {
        for name in ["unsupported-firstpage-renumbered.tex", "unsupported-firstpage-next.tex"] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files(name))) { error in
                XCTAssertTrue(String(describing: error).contains("Unsupported shipout/firstpage hook at first physical shipout"))
            }
        }
    }

    func testBackendHookUsesCurrentDefinitionBetweenDocumentHooks() throws {
        let name = "backend-hook-order.tex"
        let result = try Baren.compile(entry: "main.tex", files: files(name))
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, try expected(name))
    }

    func testStandardBackendHeaderIsRetainedAndWrittenOnceAcrossTwoPages() throws {
        let name = "backend-header-two-pages.tex"
        var document = try Baren.compile(entry: "main.tex", files: files(name, withBackend: true),
                                         fontProfile: .computerModern, engineProfile: .dvi)
        XCTAssertEqual(document.pages.count, 2)
        XCTAssertEqual(document.dviHeaderFiles, ["l3backend-dvips.pro"])
        let dvi = String(decoding: try document.classicDVI(), as: UTF8.self)
        XCTAssertEqual(dvi.components(separatedBy: "header=l3backend-dvips.pro").count, 2)
        document.dviHeaderFiles = ["other.pro"]
        XCTAssertThrowsError(try document.classicDVI())
    }

    func testRedefinedBackendHeaderAndPostScriptStrokeStayExplicitlyUnsupported() throws {
        for (name, reason) in [("unsupported-backend-header-redefinition.tex", "Unsupported shipout/firstpage hook at first physical shipout"),
                               ("unsupported-stroke.tex", "Unsupported DVI special: ps:SDict begin")] {
            XCTAssertThrowsError(try Baren.compile(entry: "main.tex", files: files(name, withBackend: true))) { error in
                XCTAssertTrue(String(describing: error).contains(reason), "\(name): \(error)")
            }
        }
    }
}
