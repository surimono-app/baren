import Foundation
import XCTest
@testable import BarenCore

final class NFSSTypewriterSeriesTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-typewriter-series")
    }

    private func compile(_ name: String) throws -> PageDocument {
        let source = try String(contentsOf: fixtures.appendingPathComponent(name), encoding: .utf8)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: [
            "main.tex": source.replacingOccurrences(of: #"\documentclass{article}"#,
                                                       with: #"\documentclass{probe}"#),
            "probe.cls": initial
        ], fontProfile: .computerModern)
    }

    func testTypewriterSeriesAndSubstitutionMatchOriginalTraces() throws {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in expected.cases.keys.sorted() where !name.hasPrefix("negative/") {
            let document = try compile(name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-CMTT:") }, expected.cases[name]?.trace, name)
            XCTAssertEqual(document.pages.count, 1, name)
        }
    }

    func testUnsupportedTypewriterProgramsRemainExplicit() throws {
        for (name, reason) in [
            ("outside-unchanged-sub-helper", "A redefined helper during NFSS body acquisition is unsupported"),
            ("outside-preamble-correction", "A redefined helper during NFSS body acquisition is unsupported"),
            ("outside-unchanged-extract", "A redefined helper during NFSS body acquisition is unsupported"),
            ("altered-sub-helper", "A redefined helper during NFSS body acquisition is unsupported"),
            ("nonstandard-substitution", "This typewriter body substitution is unsupported"),
            ("nested-target-substitution", "Missing declared font shape: OT1/cmr/m/n"),
            ("typewriter-shape", "Series or shape adjustment with a changed NFSS loader is unsupported"),
            ("changed-font-info", "A redefined helper during NFSS body acquisition is unsupported"),
            ("size-substitution", "A nested or size-changing typewriter body substitution is unsupported")
        ] {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(name): \($0)")
            }
        }
    }

    func testEverySubstitutionCacheKeyRetainsTheInstanceLimit() throws {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        let font = FontInstance(name: "cmtt9", size: 9 * 65536)
        for index in 0..<4095 { engine.acquiredBodyFonts["prior/\(index)"] = font }
        try engine.rememberNativeBodyFontCache("OT1/cmtt/bx/n/9", font: font)
        XCTAssertEqual(engine.acquiredBodyFonts.count, 4096)
        XCTAssertThrowsError(try engine.rememberNativeBodyFontCache("OT1/cmtt/m/n/9", font: font)) {
            XCTAssertTrue(String(describing: $0).contains("NFSS body font instance limit exceeded"))
        }
        XCTAssertEqual(engine.acquiredBodyFonts.count, 4096)
        XCTAssertNil(engine.getMeaning(engine.controlToken("OT1/cmtt/m/n/9")))
        try engine.rememberNativeBodyFontCache("OT1/cmtt/bx/n/9", font: font)
        XCTAssertEqual(engine.acquiredBodyFonts.count, 4096)
    }
}
