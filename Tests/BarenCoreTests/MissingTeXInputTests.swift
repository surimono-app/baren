import Foundation
import XCTest
@testable import BarenCore

final class MissingTeXInputTests: XCTestCase {
    private func failure(_ source: String, extra: [String: String] = [:]) throws -> EngineDiagnostic {
        var files = extra
        files["main.tex"] = source
        do {
            _ = try Baren.compileProject(entry: "main.tex", files: files)
        } catch let error as EngineDiagnostic {
            return error
        }
        throw BarenError("Expected compilation to fail")
    }

    func testRequiredInputUsesExecutedNameAndKeepsExistingWireDiagnostic() throws {
        let error = try failure(#"\def\file{relative/./part}\input{\file}"#)
        let missing = try XCTUnwrap(error.missingInput)
        XCTAssertEqual(missing.path, "relative/part.tex")
        XCTAssertFalse(missing.projectOnly)
        XCTAssertTrue(error.reason.hasPrefix("Cannot read input:"))
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(error))
        let object = try XCTUnwrap(encoded as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["point", "reason", "inputStack"])
        let scoped = try failure(#"\input{./local.sty}"#)
        XCTAssertEqual(scoped.missingInput?.path, "local.sty")
        XCTAssertEqual(scoped.missingInput?.projectOnly, true)
    }

    func testClassAndNestedPackageExposeOnlyTheMissingFile() throws {
        XCTAssertEqual(try failure(#"\documentclass{article}"#).missingInput?.path, "article.cls")
        let error = try failure(#"\documentclass{paper}"#, extra: ["paper.cls": #"\RequirePackage{inside}"#])
        XCTAssertEqual(error.missingInput?.path, "inside.sty")
        XCTAssertEqual(error.missingInput?.projectOnly, false)
        XCTAssertTrue(error.inputStack.contains { $0.file == "paper.cls" })
    }

    func testNoHintForAnOptionalProbeRootInvalidNameOrLookalikeMessage() throws {
        for text in [#"\input{../outside.sty}"#, #"\errmessage{Cannot read input: article.cls}"#,
                     #"\IfFileExists{article.cls}{A}{\undefinedcommand}"#,
                     #"\iffalse\input{never}\fi\undefinedcommand"#] {
            XCTAssertNil(try failure(text).missingInput, text)
        }
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: [:])) { error in
            XCTAssertNil((error as? EngineDiagnostic)?.missingInput)
        }
        let actual = try failure(#"\IfFileExists{optional.sty}{A}{\input{required}}"#)
        XCTAssertEqual(actual.missingInput?.path, "required.tex")
    }

    func testHostDenialAndLimitsNeverBecomePackageSuggestions() throws {
        for denial in [true, false] {
            let input = try HostInputs(entry: "main.tex", source: .text(#"\input{part}"#),
                                       dependencyLimit: 0, probeLimit: 16) { _, _ in
                if denial { throw BarenError("Cannot read input: part.tex") }
                return (Data("Part".utf8), true)
            }
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", project: .host(input), maxPasses: 5)) {
                XCTAssertNil(($0 as? EngineDiagnostic)?.missingInput)
            }
            let error = try XCTUnwrap(input.failure as? BarenError)
            if denial { XCTAssertEqual(error.description, "Cannot read input: part.tex") }
            else { XCTAssertEqual(error.requirement, .hostInputLimit) }
        }
    }
}
