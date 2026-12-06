import Foundation
import XCTest
@testable import BarenCore

final class FormatCatcodeTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let trace: [String] }
        let cases: [String: Case]
    }

    private func compare(_ name: String) throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/format-catcodes")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: root.appendingPathComponent("expected.json")))
        let source = try String(contentsOf: root.appendingPathComponent(name + ".tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{baren}"#)
        let output = try Baren.compile(entry: "main.tex", files: ["main.tex": source])
        XCTAssertEqual(output.messages.filter { $0.hasPrefix("BAREN-CAT:") }, reference.cases[name]?.trace)
    }


    func testGlobalPrefixesAndGlobaldefsScope() throws { try compare("prefix-scope") }
    func testPendingAfterassignmentObservesTheUpdatedCategory() throws { try compare("afterassignment") }
    func testAliasesAndNestedGroupRestoration() throws { try compare("nested-alias") }
    func testAfterassignmentArgumentConsumesTheKernelTrailingRelax() throws { try compare("makeat-after-token") }

    func testAnUnrelatedNonAssignmentStillRejectsGlobal() throws {
        for value in [-1, 0, 1] {
            XCTAssertThrowsError(try TeXEngine.evaluate(entry: "main.tex", files: ["main.tex":
                "\\globaldefs=\(value) \\global X"]))
        }
    }
}
