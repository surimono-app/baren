import Foundation
import XCTest
@testable import BarenCore

final class NFSSTypewriterShapesTests: XCTestCase {
    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-typewriter-shapes")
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

    func testOrderedShapeAndSeriesRequestsMatchOriginalTraces() throws {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        for name in expected.cases.keys.sorted() where !name.hasPrefix("negative/") {
            let document = try compile(name)
            XCTAssertEqual(expected.cases[name]?.exit, 0, name)
            XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-CMTT-SHAPE:") },
                           expected.cases[name]?.trace, name)
            XCTAssertEqual(document.pages.count, 1, name)
        }
    }

    func testUnsupportedShapeProgramsRemainExplicit() throws {
        for (name, reason) in [
            ("slanted-shape", "Series or shape adjustment with a changed NFSS loader is unsupported"),
            ("changed-shape-rule", "A redefined helper during NFSS body acquisition is unsupported"),
            ("changed-merge-helper", "A redefined helper during NFSS body acquisition is unsupported"),
            ("nonliteral-default", "A nonliteral NFSS shape default during body acquisition is unsupported"),
            ("nonliteral-request", "A nonliteral deferred shape request during NFSS body acquisition is unsupported"),
            ("unsupported-default", "A nonliteral NFSS shape default during body acquisition is unsupported"),
            ("afterassignment", "Pending afterassignment during NFSS shape declaration is unsupported"),
            ("family-after-pending", "Changing the family after a deferred NFSS shape request is unsupported"),
            ("family-after-multiple-pending", "Changing the family after a deferred NFSS shape request is unsupported"),
            ("nonzero-globaldefs", "Nonzero globaldefs is unsupported for the modeled format command"),
            ("changed-deferred-program", "A changed deferred series program during NFSS body acquisition is unsupported"),
            ("outside-changed-default", "A redefined helper during NFSS body acquisition is unsupported"),
            ("outside-changed-shape-rule", "A redefined helper during NFSS body acquisition is unsupported"),
            ("outside-changed-shape-helper", "A redefined helper during NFSS body acquisition is unsupported"),
            ("masked-target-global", "An altered globally defined NFSS body font cache is unsupported"),
            ("masked-source-global", "An altered globally defined NFSS body font cache is unsupported"),
            ("italic-target-substitution", "NFSS substitution or size functions during body acquisition are unsupported")
        ] {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(name): \($0)")
            }
        }
    }

    func testRestoredTypewriterShapeDoesNotResetTheTextualFontKey() throws {
        let document = try compile("05-scoped-cache.tex")
        let bodyFonts = document.pages.flatMap(\.runs).filter { $0.role == "body" }.map(\.texFont)
        XCTAssertTrue(bodyFonts.contains("cmitt10"))
        XCTAssertEqual(bodyFonts.first, "cmtt9")
        XCTAssertEqual(bodyFonts.last, "cmtt9")
    }
}
