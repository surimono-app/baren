import Foundation
import XCTest
@testable import BarenCore

final class IntegerLookaheadTests: XCTestCase {
    private struct Reference: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let modes: [String: Case]
    }

    func testCharacterConstantAtPackageEndKeepsTheLoaderBoundary() throws {
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/integer-lookahead/package-eof")
        let reference = try JSONDecoder().decode(Reference.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let main = try String(contentsOf: fixtures.appendingPathComponent("main.tex"), encoding: .utf8)
            .replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let package = try String(contentsOf: fixtures.appendingPathComponent("probea.sty"), encoding: .utf8)

        for (profile, mode) in [(BarenEngineProfile.standard, "pdf"), (.dvi, "dvi")] {
            let expected = try XCTUnwrap(reference.modes[mode])
            XCTAssertEqual(expected.exit, 0, mode)
            let result = try Baren.compileProject(entry: "main.tex",
                files: ["main.tex": main, "probe.cls": "", "probea.sty": package], engineProfile: profile)
            XCTAssertEqual(result.document.messages.filter { $0.hasPrefix("FVAR:") }, expected.trace, mode)
        }
    }
}
