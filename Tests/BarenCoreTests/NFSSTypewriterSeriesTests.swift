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
        for name in expected.cases.keys.sorted() where !name.hasPrefix("negative/") || name == "negative/typewriter-shape.tex" {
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
            ("changed-font-info", "A redefined helper during NFSS body acquisition is unsupported"),
            ("size-substitution", "A nested or size-changing typewriter body substitution is unsupported"),
            ("masked-target-global", "An altered globally defined NFSS body font cache is unsupported"),
            ("masked-source-global", "An altered globally defined NFSS body font cache is unsupported")
        ] {
            XCTAssertThrowsError(try compile("negative/" + name + ".tex"), name) {
                XCTAssertTrue(String(describing: $0).contains(reason), "\(name): \($0)")
            }
        }
    }

    func testSubstitutionChecksBothKeysBeforePublishingEither() throws {
        let request = #"\fontfamily{cmtt}\fontseries{bx}\fontshape{n}\fontsize{9}{11}\selectfont"#
        func makeJob(_ body: String) -> EngineJob {
            let main = #"\documentclass{probe}\pagestyle{empty}\begin{document}"# + body + #"\end{document}"#
            let initial = #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize"#
            return EngineJob(project: .memory(["main.tex": .text(main), "probe.cls": .text(initial)]),
                             fontProfile: .computerModern)
        }
        let target = "OT1/cmtt/m/n/9"
        let requested = "OT1/cmtt/bx/n/9"
        let initial = makeJob("")
        _ = try initial.run("main.tex")
        XCTAssertNil(initial.nfssFonts.body[target])
        XCTAssertNil(initial.nfssFonts.body[requested])
        func prepared(available: Int, prefix: String = "") -> EngineJob {
            let engine = makeJob(prefix + request)
            let font = FontInstance(name: "cmr10", size: 655_360)
            let count = NFSSFontInventory.bodyLimit - initial.nfssFonts.body.count - available
            for i in 0..<count {
                XCTAssertTrue(engine.nfssFonts.register(font, as: "prior/\(i)"))
            }
            return engine
        }

        let full = prepared(available: 1)
        XCTAssertThrowsError(try full.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("NFSS body font instance limit exceeded"), "\($0)")
        }
        for name in [requested, target] {
            XCTAssertNil(full.nfssFonts.body[name])
            XCTAssertFalse(full.state.nativeNFSSFontCaches.contains(.control(name)))
            if case .textFont? = full.getMeaning(full.controlToken(name)) {
                XCTFail("Published an incomplete substitution for \(name)")
            }
        }
        XCTAssertEqual(full.nfssFonts.body.count, 4095)

        // If the regular face was already selected, only one new slot is needed.
        for prefix in ["", #"\fontfamily{cmtt}\fontseries{m}\fontshape{n}\fontsize{9}{11}\selectfont"#] {
            let job = prepared(available: 2, prefix: prefix)
            _ = try job.run("main.tex")
            XCTAssertEqual(job.nfssFonts.body.count, 4096)
            XCTAssertEqual(job.nfssFonts.body[target], FontInstance(name: "cmtt9", size: 9 * 65_536))
            XCTAssertEqual(job.nfssFonts.body[requested], job.nfssFonts.body[target])
        }
    }

    func testEverySubstitutionCacheKeyRetainsTheInstanceLimit() throws {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        let font = FontInstance(name: "cmtt9", size: 9 * 65536)
        for index in 0..<4095 { XCTAssertTrue(engine.nfssFonts.register(font, as: "prior/\(index)")) }
        try engine.rememberNativeBodyFontCache("OT1/cmtt/bx/n/9", font: font)
        XCTAssertEqual(engine.nfssFonts.body.count, 4096)
        XCTAssertThrowsError(try engine.rememberNativeBodyFontCache("OT1/cmtt/m/n/9", font: font)) {
            XCTAssertTrue(String(describing: $0).contains("NFSS body font instance limit exceeded"))
        }
        XCTAssertEqual(engine.nfssFonts.body.count, 4096)
        XCTAssertNil(engine.getMeaning(engine.controlToken("OT1/cmtt/m/n/9")))
        try engine.rememberNativeBodyFontCache("OT1/cmtt/bx/n/9", font: font)
        XCTAssertEqual(engine.nfssFonts.body.count, 4096)
    }

    func testExecutedCacheRegistrationPreservesScopedInvalidation() throws {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        let name = "OT1/cmtt/m/n/9", symbol = TeXSymbol.control(name)
        let font = FontInstance(name: "cmtt9", size: 9 * 65536)
        let other = FontInstance(name: "cmr9", size: 9 * 65536)
        engine.beginGroup(.simple, semi: false)
        engine.beginGroup(.simple, semi: false)
        engine.assign(symbol, .textFont(font), global: true)
        try engine.rememberExecutedBodyFontCache(name, font: font)
        XCTAssertEqual(engine.nfssFonts.body[name], font)
        XCTAssertTrue(engine.state.nativeNFSSFontCaches.contains(symbol))
        XCTAssertTrue(engine.saved.allSatisfy { $0.nativeNFSSFontCaches.contains(symbol) })

        // An equal local assignment still invalidates current provenance;
        // closing that group restores the proven global definition.
        engine.assign(symbol, .textFont(font), global: false)
        XCTAssertFalse(engine.state.nativeNFSSFontCaches.contains(symbol))
        try engine.endGroup(semi: false)
        XCTAssertTrue(engine.state.nativeNFSSFontCaches.contains(symbol))
        guard case .textFont(let restored)? = engine.getMeaning(engine.controlToken(name)) else {
            return XCTFail("The global font selector was not restored")
        }
        XCTAssertEqual(restored, font)

        engine.assign(symbol, .textFont(other), global: true)
        XCTAssertFalse(engine.state.nativeNFSSFontCaches.contains(symbol))
        XCTAssertTrue(engine.saved.allSatisfy { !$0.nativeNFSSFontCaches.contains(symbol) })
        try engine.endGroup(semi: false)
        guard case .textFont(let changed)? = engine.getMeaning(engine.controlToken(name)) else {
            return XCTFail("The later global font selector was lost")
        }
        XCTAssertEqual(changed, other)
    }

    func testExecutedCacheRejectsMaskedGlobalChangesWithoutRepairingThem() throws {
        for name in ["OT1/cmtt/bx/n/9", "OT1/cmtt/m/n/9"] {
            let engine = EngineJob(project: .memory(["main.tex": .text("")]))
            let symbol = TeXSymbol.control(name)
            let font = FontInstance(name: "cmtt9", size: 9 * 65536)
            let other = FontInstance(name: "cmr9", size: 9 * 65536)
            try engine.rememberNativeBodyFontCache(name, font: font)
            engine.beginGroup(.simple, semi: false)
            engine.assign(symbol, .textFont(other), global: true)
            engine.assign(symbol, .textFont(font), global: false)
            XCTAssertThrowsError(try engine.rememberExecutedBodyFontCache(name, font: font)) {
                XCTAssertTrue(String(describing: $0).contains("An altered globally defined NFSS body font cache is unsupported"))
            }
            XCTAssertFalse(engine.state.nativeNFSSFontCaches.contains(symbol))
            XCTAssertTrue(engine.saved.allSatisfy { !$0.nativeNFSSFontCaches.contains(symbol) })
            XCTAssertEqual(engine.nfssFonts.body.count, 1)
            try engine.endGroup(semi: false)
            guard case .textFont(let restored)? = engine.getMeaning(engine.controlToken(name)) else {
                return XCTFail("The callback's global definition was lost")
            }
            XCTAssertEqual(restored, other, name)
        }
    }

    func testExecutedCacheChecksEverySavedScope() throws {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        let name = "OT1/cmtt/m/n/9", symbol = TeXSymbol.control(name)
        let font = FontInstance(name: "cmtt9", size: 9 * 65536)
        let other = FontInstance(name: "cmr9", size: 9 * 65536)
        engine.assign(symbol, .textFont(other), global: true)
        engine.beginGroup(.simple, semi: false)
        engine.assign(symbol, .textFont(font), global: false)
        engine.beginGroup(.simple, semi: false)
        // The current and nearest saved selectors agree; the outer one must
        // still survive when both caller groups eventually close.
        XCTAssertThrowsError(try engine.rememberExecutedBodyFontCache(name, font: font))
        XCTAssertTrue(engine.nfssFonts.body.isEmpty)
        try engine.endGroup(semi: false)
        try engine.endGroup(semi: false)
        guard case .textFont(let restored)? = engine.getMeaning(engine.controlToken(name)) else {
            return XCTFail("The outer font definition was lost")
        }
        XCTAssertEqual(restored, other)
    }

    func testExecutedCacheRegistrationRetainsTheInstanceLimit() throws {
        let engine = EngineJob(project: .memory(["main.tex": .text("")]))
        let name = "OT1/cmtt/m/n/9", symbol = TeXSymbol.control(name)
        let font = FontInstance(name: "cmtt9", size: 9 * 65536)
        for index in 0..<4095 { XCTAssertTrue(engine.nfssFonts.register(font, as: "prior/\(index)")) }
        let withOneSlot = engine.nfssFonts
        XCTAssertTrue(engine.nfssFonts.register(font, as: "prior/4095"))
        engine.assign(symbol, .textFont(font), global: true)
        XCTAssertThrowsError(try engine.rememberExecutedBodyFontCache(name, font: font)) {
            XCTAssertTrue(String(describing: $0).contains("NFSS body font instance limit exceeded"))
        }
        XCTAssertEqual(engine.nfssFonts.body.count, 4096)
        XCTAssertFalse(engine.state.nativeNFSSFontCaches.contains(symbol))
        XCTAssertNil(engine.nfssFonts.body[name])
        engine.nfssFonts = withOneSlot
        try engine.rememberExecutedBodyFontCache(name, font: font)
        try engine.rememberExecutedBodyFontCache(name, font: font)
        XCTAssertEqual(engine.nfssFonts.body.count, 4096)
    }
}
