import Foundation
import XCTest
@testable import BarenCore

final class BeginPackageLoadTests: XCTestCase {
    private var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/begin-package-load")
    }

    private func evaluate(_ source: String) throws -> EngineResult {
        var files = ["main.tex": source.replacingOccurrences(of: "{article}", with: "{baren}")]
        for name in ["lateinner.sty", "lateouter.sty", "latekey.sty"] {
            files[name] = try String(contentsOf: fixture.appendingPathComponent(name), encoding: .utf8)
        }
        return try TeXEngine.evaluate(entry: "main.tex", files: files)
    }

    func testBeginHookCanLoadDependenciesPassOptionsAndRunPackageHooks() throws {
        let source = try String(contentsOf: fixture.appendingPathComponent("deferred.tex"), encoding: .utf8)
        let result = try evaluate(source)
        XCTAssertEqual(result.messages, ["BAREN-BEGIN=before", "BAREN-OPTION=chosen",
            "BAREN-PACKAGE-HOOK=run", "BAREN-PACKAGE-END=run", "BAREN-BEGIN=after", "BAREN-END=done"])
        XCTAssertEqual(result.inputs.filter { $0.hasSuffix(".sty") }, ["lateouter.sty", "lateinner.sty"])
    }

    func testPackageLoadedAtDocumentEntryCanProcessKeyOptions() throws {
        let source = try String(contentsOf: fixture.appendingPathComponent("deferred-key.tex"), encoding: .utf8)
        XCTAssertEqual(try evaluate(source).messages, ["BAREN-KEY=evening"])
    }

    func testBodyEndHookAndGroupsStillRejectPackageLoading() throws {
        for name in ["body", "end-hook", "group"] {
            let source = try String(contentsOf: fixture.appendingPathComponent("rejected/" + name + ".tex"), encoding: .utf8)
            XCTAssertThrowsError(try evaluate(source), name) { error in
                XCTAssertTrue(String(describing: error).contains("Class and package loading requires the top-level preamble"), String(describing: error))
            }
        }
    }

    func testBeginHookStillRejectsASecondDocumentClass() throws {
        let source = try String(contentsOf: fixture.appendingPathComponent("rejected/second-class.tex"), encoding: .utf8)
        XCTAssertThrowsError(try evaluate(source)) { error in
            XCTAssertTrue(String(describing: error).contains("Duplicate documentclass"), String(describing: error))
        }
    }
}
