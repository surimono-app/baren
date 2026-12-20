import Foundation
import XCTest
@testable import BarenCore

final class NFSSBodyAcquisitionTests: XCTestCase {
    func testUnboundPrimitiveChecksFollowTheCurrentTableAndPickupProbe() throws {
        let job = EngineJob(project: try ProjectInputs(files: ["main.tex": ""]))
        let controls = [
            "begingroup", "endgroup", "let", "def", "edef", "xdef", "font", "hyphenchar", "skewchar",
            "global", "expandafter", "ifx", "csname", "endcsname", "relax", "string",
            "if", "ifdim", "else", "fi", "the", "escapechar"
        ]
        try job.checkBodyAcquisitionPrimitives()
        XCTAssertTrue(job.verifiedUnboundBodyPrimitives)
        try job.checkBodyAcquisitionPrimitives()
        for name in controls {
            job.beginGroup(.simple, semi: false)
            let symbol = TeXSymbol.control(name)
            job.assign(symbol, .undefined, global: false)
            XCTAssertThrowsError(try job.checkBodyAcquisitionPrimitives()) { error in
                XCTAssertTrue(String(describing: error).contains("unsupported: " + name), "\(error)")
            }
            job.assign(symbol, .alias(symbol), global: false)
            try job.checkBodyAcquisitionPrimitives()
            job.assign(symbol, .characterConstant(0), global: false)
            XCTAssertThrowsError(try job.checkBodyAcquisitionPrimitives())
            try job.endGroup(semi: false)
            try job.checkBodyAcquisitionPrimitives()
        }
        let probe = MathPickupProbe(depth: 0, conditions: 0)
        job.state.definitions.pickupProbe = probe
        try job.checkBodyAcquisitionPrimitives()
        XCTAssertFalse(probe.rejected)
        XCTAssertEqual(probe.ordinaryReads, Set(controls.map(TeXSymbol.control)))
        job.state.definitions.pickupProbe = nil
        job.beginGroup(.simple, semi: false)
        job.assign(.control("global"), .alias(.control("the")), global: true)
        try job.endGroup(semi: false)
        XCTAssertThrowsError(try job.checkBodyAcquisitionPrimitives())
    }

    private struct Observations: Decodable {
        struct Case: Decodable { let exit: Int; let trace: [String] }
        let cases: [String: Case]
    }

    private var fixtures: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/nfss-body-acquisition")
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

    private func compare(_ name: String) throws -> PageDocument {
        let expected = try JSONDecoder().decode(Observations.self,
            from: Data(contentsOf: fixtures.appendingPathComponent("expected.json")))
        let row = try XCTUnwrap(expected.cases[name])
        XCTAssertEqual(row.exit, 0, name)
        let document = try compile(name)
        XCTAssertEqual(document.messages.filter { $0.hasPrefix("BAREN-NFSS-BODY:") }, row.trace, name)
        XCTAssertEqual(document.pages.count, 1, name)
        return document
    }

    func testSizeSpellingProducesDistinctGlobalAcquisitions() throws {
        _ = try compare("01-cache-spelling.tex")
    }

    func testAcquiredFontMeaningSurvivesTheRequestGroup() throws {
        _ = try compare("02-global-acquisition.tex")
    }

    func testBodyWrapperReusesAFontAcquiredInThePreamble() throws {
        _ = try compare("03-existing-key.tex")
    }

    func testNewSpellingResolvesTheCurrentDeclarationWithoutReplacingTheOldKey() throws {
        let document = try compare("04-redeclared-typewriter-shape.tex")
        let body = document.pages.flatMap(\.runs).filter { $0.role == "body" }
        XCTAssertEqual(body.filter { $0.text.contains("C") }.map(\.texFont), ["cmtt10"])
        XCTAssertTrue(body.filter { $0.text.contains("A") || $0.text.contains("B") || $0.text.contains("D") }
            .allSatisfy { $0.texFont == "cmtt9" })
    }

    func testAftergroupObservesRestoredLocalsBeforeTheNewFontIsSelected() throws {
        _ = try compare("05-aftergroup.tex")
    }

    func testStandardOutputCanReuseTheSameAcquiredPhysicalFontMeaning() throws {
        _ = try compare("06-output-cache-hit.tex")
    }

    func testUnchangedLoaderRetainsTheExistingCustomFamilySetupPath() throws {
        _ = try compare("07-unchanged-custom-setup.tex")
    }

    func testBoxExecutionCompletesAcquisitionAndSharesTheGlobalCache() throws {
        _ = try compare("08-boxed-body-acquisition.tex")
    }

    func testDeferredTypewriterSeriesMatchesTheUnchangedOriginal() throws {
        _ = try compare("negative/series-adjustment.tex")
    }

    func testUnimplementedAcquisitionStagesRemainExplicitBoundaries() throws {
        let cases = [
            ("changed-page-loader", "A redefined try@load@fontshape during standard page output is unsupported"),
            ("substitution", "NFSS substitution or size functions during body acquisition are unsupported"),
            ("changed-request", "Changing the request inside an NFSS body loader is unsupported"),
            ("pending-assignment", "Pending afterassignment during NFSS body acquisition is unsupported"),
            ("modified-extract", "A redefined helper during NFSS body acquisition is unsupported: extract@font"),
            ("modified-family-setup", "A redefined NFSS declaration program during body acquisition is unsupported"),
            ("modified-shape-program", "A redefined NFSS declaration program during body acquisition is unsupported"),
            ("changed-shared-physical-font", "Changing a shared physical font during NFSS body acquisition is unsupported"),
            ("nonstandard-declared-setup", "A nonstandard NFSS body family setup is unsupported"),
            ("modified-global-primitive", "A redefined primitive during NFSS body acquisition is unsupported: global"),
            ("mixed-physical-policies", "Mixed physical-font hyphen policies during NFSS body acquisition are unsupported"),
            ("loader-futurelet", "Inspecting an NFSS body acquisition continuation is unsupported"),
            ("loader-argument", "Inspecting an NFSS body acquisition continuation is unsupported"),
            ("aftergroup-lookahead", "Inspecting an NFSS body acquisition continuation is unsupported"),
            ("conditional-context", "Inspecting conditional state during NFSS body acquisition is unsupported")
        ]
        for (name, diagnostic) in cases {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(diagnostic), "\(name): \($0)")
            }
        }
    }
}
