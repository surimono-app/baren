import Foundation
import XCTest
@testable import BarenCore

final class AlignedLineTests: XCTestCase {
    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/aligned-lines")
    }

    func testOriginalDimensionsHookOrderAndScope() throws {
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with:
            Data(contentsOf: fixtures.appendingPathComponent("expected.json"))) as? [String: Any])
        let cases = try XCTUnwrap(expected["cases"] as? [String: [String: Any]])
        let initial = #"""
        \def\normalsize{\fontsize{10}{12}\selectfont}\normalsize
        \hsize=345pt\linewidth=345pt\parindent=15pt\parskip=0pt plus1pt
        """#
        for name in cases.keys.sorted() {
            let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
                .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
            let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                                  fontProfile: .computerModern)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("BAREN-") },
                           cases[name]?["trace"] as? [String], name)
        }
    }
}
