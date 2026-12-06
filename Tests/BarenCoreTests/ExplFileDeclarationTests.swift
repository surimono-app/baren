import Foundation
import XCTest
@testable import BarenCore

final class ExplFileDeclarationTests: XCTestCase {
    func testPublicDeclarationsPreserveMetadataSyntaxAndProtection() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/expl-file-declarations")
        var files: [String: String] = [:]
        for name in ["metadata.tex", "declared.cls", "numbered.sty", "leadingv.sty", "emptyversion.sty", "declaredfile.ltx"] {
            files[name] = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
        }
        files["declared.cls"] = files["declared.cls"]?.replacingOccurrences(of: "{article}", with: "{baren}")
        let result = try TeXEngine.evaluate(entry: "metadata.tex", files: files)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix("BAREN-") }, [
            "BAREN-CLASS-CATCODES=11,11,9", "BAREN-CLASS-RETURN=11,11",
            "BAREN-PACKAGE-CATCODES=11,11,9", "BAREN-FILE-CATCODES=11,11,9",
            "BAREN-CLASS=2025-01-02 v2.1 Metadata class",
            "BAREN-PACKAGE=2025-01-03 v1.2 Metadata package",
            "BAREN-LEADING-V=2025-01-04 v2.0 Leading v package",
            "BAREN-EMPTY=2025-01-05 Empty version package",
            "BAREN-FILE=2025-01-06 v3.0 Metadata file",
            "BAREN-CALLER-CATCODES=8,12,10", "BAREN-PROTECTED=macro:->\\ProvidesExplPackage "
        ])
    }
}
