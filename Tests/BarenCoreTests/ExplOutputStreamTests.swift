import Foundation
import XCTest
@testable import BarenCore

final class ExplOutputStreamTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-output-streams")
    }

    private func cases() throws -> [String: [String: Any]] {
        let expected = try JSONSerialization.jsonObject(with: Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as! [String: Any]
        return expected["cases"] as! [String: [String: Any]]
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
    }

    private func observed(_ messages: [String]) -> [String] {
        messages.flatMap { $0.components(separatedBy: .newlines) }.filter { $0.hasPrefix("BAREN-") }
    }

    func testOutputStreamsMatchFrozenReferenceAllocationScopeAndFiles() throws {
        for (name, expected) in try cases().sorted(by: { $0.key < $1.key }) where expected["exit"] as! Int == 0 && name != "unicode-normalization-collision.tex" {
            for profile in [BarenEngineProfile.standard, .dvi] {
                do {
                    let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source(name), "probe.cls": ""], engineProfile: profile)
                    XCTAssertEqual(observed(result.document.messages), expected["terminal"] as! [String], name)
                    XCTAssertEqual(observed(result.auxiliary.logOnly ?? []), expected["logOnly"] as! [String], name)
                    let files = result.auxiliary.files.filter { $0.key != "main.aux" }
                    XCTAssertEqual(files, expected["files"] as! [String: String], name)
                } catch {
                    XCTFail(name + ": " + String(describing: error))
                }
            }
        }
    }

    func testOutputStreamErrorsMatchTheReferenceBoundaries() throws {
        let reasons = [
            "unicode-normalization-collision.tex": "Canonically equivalent Unicode filenames are unsupported",
            "capacity-exhausted.tex": "No room for a new",
            "duplicate-new.tex": "already defined",
            "filename-endcsname.tex": "Unexpected endcsname in expl3 filename",
            "undefined-open.tex": "Undefined control sequence",
            "unbalanced-quote.tex": "Unbalanced quotes in expl3 filename"
        ]
        for (name, reason) in reasons {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": source(name), "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains(reason) == true, name + ": " + String(describing: error))
            }
        }
    }

    func testOutputStreamsRetainVirtualPathAndShellWriteRestrictions() throws {
        for filename in ["../escape.txt", "/absolute.txt"] {
            let input = #"\documentclass{probe}\ExplSyntaxOn\iow_new:N\g_probe_iow\iow_open:Nn\g_probe_iow{"#
                + filename + #"}\ExplSyntaxOff\begin{document}Probe.\end{document}"#
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": input, "probe.cls": ""])) { error in
                XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Invalid project path") == true, String(describing: error))
            }
        }
        let shell = #"\documentclass{probe}\ExplSyntaxOn\chardef\shellstream=18\iow_now:Nn\shellstream{unavailable}\ExplSyntaxOff\begin{document}Probe.\end{document}"#
        XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": shell, "probe.cls": ""])) { error in
            XCTAssertTrue((error as? EngineDiagnostic)?.reason.contains("Shell write stream is unavailable") == true, String(describing: error))
        }
    }
}
