import Foundation
import XCTest
@testable import BarenCore

final class ExplFileTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-files")
    }

    func testFileInputMatchesFrozenReferenceLookupContextAndAssignmentOrder() throws {
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        for (name, row) in (expected["cases"] as! [String: [String: Any]]).sorted(by: { $0.key < $1.key }) {
            var files: [String: String] = ["probe.cls": ""]
            for path in (row["sources"] as! [String: String]).keys {
                files[path] = try String(contentsOf: fixtures.appendingPathComponent(name).appendingPathComponent(path), encoding: .utf8)
            }
            files["main.tex"] = files["main.tex"]!.replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            for profile in [BarenEngineProfile.standard, .dvi] {
                do {
                    let result = try Baren.compileProject(entry: "main.tex", files: files, engineProfile: profile)
                    let actual = result.document.messages.flatMap { $0.components(separatedBy: .newlines) }.filter { $0.hasPrefix("BAREN-") }
                    XCTAssertEqual(actual, row["terminal"] as! [String], name)
                } catch { XCTFail(name + ": " + String(describing: error)) }
            }
        }
    }

    func testFileLookupRetainsVirtualPathRestrictionsAndMissingFileErrors() throws {
        for (path, reason) in [("../outside", "Invalid project path"), ("/absolute", "Invalid project path"), ("missing", "File not found")] {
            let source = #"\documentclass{probe}\ExplSyntaxOn\file_input:n{"# + path + #"}\ExplSyntaxOff\begin{document}Probe.\end{document}"#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true, String(describing: error))
            }
        }
    }
}
