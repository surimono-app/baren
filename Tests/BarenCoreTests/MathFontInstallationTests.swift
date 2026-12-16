import XCTest
@testable import BarenCore

final class MathFontInstallationTests: XCTestCase {
    private let sizes = NFSSMathSizes(text: 655_360, script: 484_966, scriptscript: 393_216)

    private func probe(_ source: String, profile: BarenEngineProfile) throws -> EngineJob {
        EngineJob(project: try ProjectInputs(files: [
            "main.tex": source,
            "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#
        ]), fontProfile: .computerModern, engineProfile: profile)
    }

    func testUnresolvedOperatorStopsBeforePublishingTheFirstInstallation() throws {
        let source = #"""
        \documentclass{probe}
        \DeclareSymbolFont{operators}{OT1}{ztmcm}{m}{n}
        \DeclareMathSizes{10}{10}{7.4}{6}
        \pagestyle{empty}\begin{document}$1$\end{document}
        """#
        let job = try probe(source, profile: .dvi)

        XCTAssertThrowsError(try job.run("main.tex")) { error in
            XCTAssertEqual((error as? BarenError)?.description, "Unavailable math font for family 0: OT1/ztmcm/m/n")
        }
        XCTAssertNil(job.installedVersionProgram)
        XCTAssertNil(job.lastMathFontSettings)
        XCTAssertNil(job.lastRecordedMathSizes)
    }

    func testFailedBoldSetupPreservesInstalledVersionAndPendingRequest() throws {
        let source = #"""
        \documentclass{probe}
        \SetSymbolFont{letters}{bold}{OML}{ztmcm}{m}{it}
        \pagestyle{empty}\begin{document}$x$\mathversion{bold}$x$\end{document}
        """#
        let job = try probe(source, profile: .standard)

        XCTAssertThrowsError(try job.run("main.tex")) { error in
            XCTAssertEqual((error as? BarenError)?.description, "Unavailable math font for family 1: OML/ztmcm/m/it")
        }
        XCTAssertEqual(job.state.mathVersion, "bold")
        XCTAssertEqual(job.appliedMathVersion, "normal")
        let entries = try XCTUnwrap(job.installedVersionProgram).entries
        XCTAssertEqual(entries.first { $0.selector == .symbol("letters", 1) }?.face, "OML/cmm/m/it")
        XCTAssertFalse(job.fontIdentifiers.loaded.contains("OT1/cmr/bx/n/10"))
    }

    private func marker(_ state: TeXState) -> Int? {
        guard case .characterConstant(let value)? = state.definitions[.control("glb@currsize")] else { return nil }
        return value
    }

    func testMissingLettersPreserveInstalledFamiliesAndScopedOverrideUntilSuccessfulRetry() throws {
        let job = EngineJob(project: .memory([:]), fontProfile: .computerModern, engineProfile: .pdfTeX)
        let stock = MathParameters(usesComputerModern: true)
        // Distinct fixed meanings let us observe the global f@size copy in each scope.
        job.state.dimensions["fontsize"] = 9 * 65_536
        job.assign(.control("f@size"), .characterConstant(9), global: true)
        try job.recordMathFontSettings(stock)
        let originalSizes = try XCTUnwrap(job.lastRecordedMathSizes)
        let before = job.fontIdentifiers
        let local = FontInstance(name: "cmtt10", size: 655_360)
        job.state.localMathTextFontZero = local
        job.beginGroup(.hbox, semi: true)
        job.beginGroup(.mathShift, semi: true)
        job.state.dimensions["fontsize"] = 10 * 65_536
        job.assign(.control("f@size"), .characterConstant(10), global: false)
        var request = MathParameters(usesComputerModern: true, familyFaces: [1: "OML/ztmcm/m/it"])
        request.declaredSizes = sizes
        let scriptKeys = ["OT1/cmr/m/n/7.4", "OT1/cmr/m/n/7"]
        XCTAssertFalse(scriptKeys.contains { before.mayHaveMathRomanSelector($0) })

        XCTAssertThrowsError(try job.recordMathFontSettings(request)) { error in
            XCTAssertEqual((error as? BarenError)?.description, "Unavailable math font for family 1: OML/ztmcm/m/it")
        }
        XCTAssertEqual(job.lastMathFontSettings?.size, 9 * 65_536)
        XCTAssertEqual(job.lastMathFontSettings?.parameters, stock)
        XCTAssertEqual(job.lastRecordedMathSizes, originalSizes)
        XCTAssertEqual(job.fontIdentifiers.loaded, before.loaded)
        XCTAssertEqual(job.fontIdentifiers.names, before.names)
        XCTAssertFalse(scriptKeys.contains { job.fontIdentifiers.mayHaveMathRomanSelector($0) })
        XCTAssertEqual(job.saved.count, 2)
        for scope in job.saved + [job.state] {
            XCTAssertEqual(scope.localMathTextFontZero, local)
            XCTAssertEqual(marker(scope), 9)
        }

        // Only a complete setup may clear overrides and publish the optical substitution.
        request.familyFaces = [:]
        try job.recordMathFontSettings(request)
        XCTAssertEqual(job.lastMathFontSettings?.size, 10 * 65_536)
        XCTAssertEqual(job.lastMathFontSettings?.parameters, request)
        XCTAssertEqual(job.lastRecordedMathSizes, sizes)
        XCTAssertTrue(scriptKeys.allSatisfy { job.fontIdentifiers.mayHaveMathRomanSelector($0) })
        XCTAssertEqual(job.fontIdentifiers.names[FontInstance(name: "cmr7", size: 458_752)], scriptKeys[1])
        for scope in job.saved + [job.state] {
            XCTAssertNil(scope.localMathTextFontZero)
            XCTAssertEqual(marker(scope), 10)
        }
    }

    func testLateAlphabetFailureDoesNotSpendIdentifiersOrSelectors() throws {
        let request = MathParameters(usesComputerModern: true, familyFaces: [4: "OT1/cmr/m/n"])
        let layout = MathLayout(baseSize: 655_360, metrics: try EngineJob.fixedFontMetrics.get(), parameters: request)
        for physical in [false, true] {
            let job = EngineJob(project: .memory([:]), fontProfile: .computerModern)
            // The text face is already loaded. Leave room for script but not scriptscript.
            for i in 1..<4095 {
                if physical {
                    job.fontIdentifiers.names[FontInstance(name: "reserved", size: Int64(i))] = "reserved/\(i)"
                } else {
                    job.fontIdentifiers.loaded.insert("reserved/\(i)")
                }
            }
            let before = job.fontIdentifiers
            for _ in 0..<2 {
                XCTAssertThrowsError(try job.registerMathFontIdentifiers(layout, parameters: request, only: 4)) { error in
                    XCTAssertEqual((error as? EngineDiagnostic)?.reason,
                                   (physical ? "Physical" : "NFSS") + " font identifier limit exceeded")
                }
                XCTAssertTrue(job.fontIdentifiers.loaded == before.loaded)
                XCTAssertTrue(job.fontIdentifiers.names == before.names)
                XCTAssertFalse(job.fontIdentifiers.mayHaveMathRomanSelector("OT1/cmr/m/n/7"))
            }
        }
    }

    func testRejectedPhysicalFontDoesNotTurnARetryIntoACacheHit() throws {
        let job = EngineJob(project: .memory([:]), fontProfile: .computerModern)
        for i in 1..<4096 {
            job.fontIdentifiers.names[FontInstance(name: "reserved", size: Int64(i))] = "reserved/\(i)"
        }
        let key = "OT1/cmr/m/n/7"
        let target = FontInstance(name: "cmr7", size: 458_752)
        for _ in 0..<2 {
            XCTAssertThrowsError(try job.registerFontIdentifier(target, named: key)) { error in
                XCTAssertEqual((error as? EngineDiagnostic)?.reason, "Physical font identifier limit exceeded")
            }
            XCTAssertFalse(job.fontIdentifiers.loaded.contains(key))
            XCTAssertNil(job.fontIdentifiers.names[target])
        }
    }
}
