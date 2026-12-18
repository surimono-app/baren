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
        XCTAssertNil(job.mathFonts.installed.program)
        XCTAssertNil(job.mathFonts.lastSettings)
        XCTAssertNil(job.mathFonts.lastSizes)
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
        XCTAssertEqual(job.mathFonts.installed.name, "normal")
        let entries = try XCTUnwrap(job.mathFonts.installed.program).entries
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
        let originalSizes = try XCTUnwrap(job.mathFonts.lastSizes)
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
        XCTAssertEqual(job.mathFonts.lastSettings?.size, 9 * 65_536)
        XCTAssertEqual(job.mathFonts.lastSettings?.parameters, stock)
        XCTAssertEqual(job.mathFonts.lastSizes, originalSizes)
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
        XCTAssertEqual(job.mathFonts.lastSettings?.size, 10 * 65_536)
        XCTAssertEqual(job.mathFonts.lastSettings?.parameters, request)
        XCTAssertEqual(job.mathFonts.lastSizes, sizes)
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

extension MathFontInstallationTests {
    private func stockSymbolFixture(
        symbols: String? = nil, extensions: String? = nil, preamble: String = "", body: String
    ) -> String {
        let declaredSymbols = symbols.map {
            "\\DeclareFontFamily{OMS}{cmsy}{}\\DeclareFontShape{OMS}{cmsy}{m}{n}{\($0)}{}"
        } ?? ""
        let declaredExtensions = extensions.map {
            "\\DeclareFontFamily{OMX}{cmex}{}\\DeclareFontShape{OMX}{cmex}{m}{n}{\($0)}{}"
        } ?? ""
        return #"\documentclass{probe}\DeclareMathSizes{10}{10}{7}{5}\pagestyle{empty}"#
            + declaredSymbols + declaredExtensions + preamble + #"\begin{document}"#
            + body + #"\end{document}"#
    }

    private func compileStockSymbolFixture(_ source: String) throws -> CompilationOutput {
        try Baren.compileProject(
            entry: "main.tex",
            files: ["main.tex": source,
                    "probe.cls": #"\def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize"#],
            fontProfile: .computerModern, engineProfile: .dvi
        )
    }

    func testInlineMathRejectsAHoleInAnyResolvedStockSymbolStyle() throws {
        let invalid = [
            "<5>cmsy5<7>cmsy7<10>cmr10",
            "<5>cmsy5<7>cmr10<10>cmsy10",
            "<5>cmr10<7>cmsy7<10>cmsy10",
        ]
        for shape in invalid {
            let source = stockSymbolFixture(symbols: shape, body: "$x$")
            XCTAssertThrowsError(try compileStockSymbolFixture(source), shape) {
                XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
            }
        }
    }

    func testEmptyInlineMathStillChecksSymbolsAndTheyTakePriority() throws {
        let badSymbols = "<5>cmsy5<7>cmr10<10>cmsy10"
        let badExtensions = "<5>cmex10<7>cmr10<10>cmex10"
        for source in [
            stockSymbolFixture(symbols: badSymbols, body: "$ $"),
            stockSymbolFixture(symbols: badSymbols, extensions: badExtensions, body: "$x$"),
        ] {
            XCTAssertThrowsError(try compileStockSymbolFixture(source)) {
                XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
            }
        }
    }

    func testSymbolCheckRunsAtFormulaCloseAfterTheBody() throws {
        let source = stockSymbolFixture(symbols: "<5>cmsy5<7>cmr10<10>cmsy10",
                                        body: #"$\global\count200=123 x$"#)
        let job = try probe(source, profile: .dvi)
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
        }
        XCTAssertEqual(job.state.counts[200], 123)
    }

    func testStockSymbolCheckLeavesTextOnlyAndValidFormulaOutputUnchanged() throws {
        let badSymbols = "<5>cmr10<7>cmr10<10>cmr10"
        let badExtensions = "<5>cmex10<7>cmr10<10>cmex10"
        let text = stockSymbolFixture(symbols: badSymbols, extensions: badExtensions, body: "Plain")
        XCTAssertEqual(try compileStockSymbolFixture(text).document.pages.count, 1)

        let body = #"$x_i^2+1+\frac{a}{b}$"#
        let implicit = try compileStockSymbolFixture(stockSymbolFixture(body: body))
        let explicit = try compileStockSymbolFixture(stockSymbolFixture(
            symbols: "<5>cmsy5<7>cmsy7<10>cmsy10", body: body
        ))
        func geometry(_ document: PageDocument) -> [String] {
            document.pages.flatMap { page -> [String] in
                let glyphs = page.runs.map { run -> String in
                    let font = run.texFont ?? "-"
                    let slot = run.texSlot.map { String($0) } ?? "-"
                    return "glyph \(run.text) \(font) \(slot) \(run.xSP) \(run.ySP) \(run.sizeSP) \(run.advanceSP)"
                }
                let rules = page.rules.map { "rule \($0.xSP) \($0.ySP) \($0.widthSP) \($0.heightSP)" }
                return ["page \(page.widthSP) \(page.heightSP)"] + glyphs + rules
            }
        }
        XCTAssertEqual(geometry(implicit.document), geometry(explicit.document))
    }

    func testRedeclarationUsesTheCachedPhysicalFontThenChecksAFreshSize() throws {
        let preamble = #"""
        \DeclareMathSizes{12}{12}{8}{6}
        \setbox2=\hbox{$x$}
        \DeclareFontShape{OMS}{cmsy}{m}{n}{<5>cmsy5<6>cmsy6<7>cmr10<8>cmr10<10>cmsy10<12>cmsy10}{}
        """#
        let first = "<5>cmsy5<6>cmsy6<7>cmsy7<8>cmsy8<10>cmsy10<12>cmsy10"
        let warm = stockSymbolFixture(symbols: first, preamble: preamble,
                                      body: #"$\typeout{CACHED:\fontname\scriptfont2}x$"#)
        XCTAssertEqual(try compileStockSymbolFixture(warm).document.messages, ["CACHED:cmsy7"])

        let fresh = stockSymbolFixture(symbols: first, preamble: preamble,
                                       body: #"\fontsize{12pt}{14pt}\selectfont$x$"#)
        XCTAssertThrowsError(try compileStockSymbolFixture(fresh)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
        }
    }

    func testDeclaredBadSymbolsDoNotDisplaceTheEarlierUnresolvedCompactOperator() throws {
        let source = stockSymbolFixture(
            symbols: "<5>cmsy5<7>cmr10<10>cmsy10",
            preamble: #"\DeclareSymbolFont{operators}{OT1}{ztmcm}{m}{n}"#, body: "$1$"
        )
        XCTAssertThrowsError(try compileStockSymbolFixture(source)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family 0: OT1/ztmcm/m/n"))
        }
    }
}

extension MathFontInstallationTests {
    func testInlineMathRejectsAHoleInAnyResolvedStockExtensionStyle() throws {
        // The 10pt selector is preloaded by the stock LaTeX format; only
        // a genuinely fresh text selector can exercise the text-size check.
        let invalid = [
            ("<5>cmex10<7>cmex10<10>cmex10<11>cmr10", #"\fontsize{11pt}{13pt}\selectfont$x$"#),
            ("<5>cmex10<7>cmr10<10>cmex10", "$x$"),
            ("<5>cmr10<7>cmex10<10>cmex10", "$x$"),
        ]
        for (shape, body) in invalid {
            let source = stockSymbolFixture(extensions: shape, preamble: #"\DeclareMathSizes{11}{11}{7}{5}"#,
                                            body: body)
            XCTAssertThrowsError(try compileStockSymbolFixture(source), shape) {
                XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
            }
        }
    }

    func testEmptyInlineMathChecksStockExtensionsAtClosureAfterTheBody() throws {
        let bad = "<5>cmex10<7>cmr10<10>cmex10"
        let empty = stockSymbolFixture(extensions: bad, body: "$ $")
        XCTAssertThrowsError(try compileStockSymbolFixture(empty)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
        }

        let assignment = stockSymbolFixture(extensions: bad, body: #"$\global\count200=456 $"#)
        let job = try probe(assignment, profile: .dvi)
        XCTAssertThrowsError(try job.run("main.tex")) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
        }
        XCTAssertEqual(job.state.counts[200], 456)
    }

    func testStockExtensionRedeclarationKeepsWarmTenPointAndChecksFreshElevenPoint() throws {
        let preamble = #"""
        \DeclareMathSizes{11}{11}{8}{6}
        \setbox2=\hbox{$x$}
        \DeclareFontShape{OMX}{cmex}{m}{n}{<5>cmex10<6>cmex10<7>cmr10<8>cmr10<10>cmex10<11>cmex10}{}
        """#
        let first = "<->sfixed*cmex10"
        let warmBody = #"$\typeout{CACHED:\fontname\scriptfont3}x$"#
        let warm = stockSymbolFixture(extensions: first, preamble: preamble, body: warmBody)
        XCTAssertEqual(try compileStockSymbolFixture(warm).document.messages, ["CACHED:cmex10"])

        let freshBody = warmBody + #"\fontsize{11pt}{13pt}\selectfont$x$"#
        let fresh = stockSymbolFixture(extensions: first, preamble: preamble, body: freshBody)
        XCTAssertThrowsError(try compileStockSymbolFixture(fresh)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
        }
    }

    func testPreloadedTenPointStockExtensionSurvivesShapeReplacementInEitherStyle() throws {
        let shape = "<5>cmex10<6>cmex10<7>cmex10<10>cmr10<11>cmex10"
        let preamble = #"\DeclareMathSizes{11}{11}{10}{6}"#
        let body = #"""
        $\typeout{TEXT:\fontname\textfont3}x$
        \fontsize{11pt}{13pt}\selectfont
        $\typeout{SCRIPT:\fontname\scriptfont3}x$
        """#
        let source = stockSymbolFixture(extensions: shape, preamble: preamble, body: body)
        XCTAssertEqual(try compileStockSymbolFixture(source).document.messages, ["TEXT:cmex10", "SCRIPT:cmex10"])
    }

    func testValidExplicitStockExtensionsKeepImplicitDVI() throws {
        let body = #"$\left(\frac{x}{y}\right)+\sum_{i=1}^2 i$"#
        let implicit = try compileStockSymbolFixture(stockSymbolFixture(body: body))
        let explicit = try compileStockSymbolFixture(stockSymbolFixture(extensions: "<->sfixed*cmex10", body: body))
        XCTAssertEqual(try implicit.document.classicDVI(), try explicit.document.classicDVI())
    }
}

extension MathFontInstallationTests {
    func testImplicitExtensionInstallationWarmsSelectorsBeforeAnyShapeDeclaration() throws {
        let preamble = #"""
        \DeclareMathSizes{11}{11}{8}{6}
        \setbox2=\hbox{$x$}
        \DeclareFontFamily{OMX}{cmex}{}
        \DeclareFontShape{OMX}{cmex}{m}{n}{<5>cmex10<6>cmex10<7>cmr10<8>cmr10<10>cmex10<11>cmex10}{}
        """#
        let warmBody = #"$\typeout{IMPLICIT-WARM:\fontname\scriptfont3}x$"#
        let warm = stockSymbolFixture(preamble: preamble, body: warmBody)
        XCTAssertEqual(try compileStockSymbolFixture(warm).document.messages, ["IMPLICIT-WARM:cmex10"])

        let freshBody = warmBody + #"\fontsize{11pt}{13pt}\selectfont$x$"#
        let fresh = stockSymbolFixture(preamble: preamble, body: freshBody)
        XCTAssertThrowsError(try compileStockSymbolFixture(fresh)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
        }
    }

    func testStockExtensionErrorDoesNotOvertakeADeclaredAlternateSymbolFace() throws {
        let setup = #"""
        \DeclareFontFamily{OMS}{cmsy}{}
        \DeclareFontShape{OMS}{cmsy}{b}{n}{<5>cmbsy5<7>cmr10<10>cmbsy10}{}
        \DeclareSymbolFont{symbols}{OMS}{cmsy}{b}{n}
        """#
        let source = stockSymbolFixture(extensions: "<5>cmex10<7>cmr10<10>cmex10", preamble: setup, body: "$x$")
        // Non-normal symbol roles are not validated by this compact path.
        // Keep the pre-existing boundary without issuing a lower-priority
        // extension error; a future exact symbol error is also acceptable.
        do { _ = try compileStockSymbolFixture(source) }
        catch { XCTAssertTrue(String(describing: error).contains("Insufficient symbol fonts")) }
    }
}

extension MathFontInstallationTests {
    func testKnownMixedStockSymbolRolesCheckCompactAndPackedMetrics() throws {
        for shape in [
            "<5>cmsy5<7>lmsy7<10>cmr10",
            "<5>cmsy5<7>rm-lmr7<10>cmsy10",
        ] {
            let source = stockSymbolFixture(symbols: shape, body: "$x$")
            XCTAssertThrowsError(try compileStockSymbolFixture(source), shape) {
                XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
            }
        }
    }

    func testKnownMixedStockSymbolsPreservePhysicalSelectionAndDiagnosticOrder() throws {
        let valid = "<5>cmsy5<7>lmsy7<10>cmsy10"
        let body = #"$\typeout{SELECTED:\fontname\scriptfont2}x^{\leq}$"#
        let rendered = try compileStockSymbolFixture(stockSymbolFixture(symbols: valid, body: body))
        XCTAssertEqual(rendered.document.messages, ["SELECTED:lmsy7"])
        XCTAssertTrue(rendered.document.pages.flatMap(\.runs).contains { $0.texFont == "lmsy7" })
        XCTAssertThrowsError(try rendered.document.classicDVI()) {
            XCTAssertEqual(($0 as? BarenError)?.description, "Classic DVI: unsupported TeX font or size: lmsy7")
        }

        let badExtension = "<5>cmex10<7>cmr10<10>cmex10"
        let deficiency = stockSymbolFixture(symbols: valid, extensions: badExtension, body: "$x$")
        XCTAssertThrowsError(try compileStockSymbolFixture(deficiency)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient extension fonts"))
        }
        let both = stockSymbolFixture(symbols: "<5>cmsy5<7>lmsy7<10>cmr10", extensions: badExtension, body: "$x$")
        XCTAssertThrowsError(try compileStockSymbolFixture(both)) {
            XCTAssertTrue(String(describing: $0).contains("Math formula deleted: Insufficient symbol fonts"))
        }
    }

    func testUnavailableDeclaredMetricIsNotReclassifiedAsAnInsufficientParameter() throws {
        let unavailable = "barenmixedmetricnotpresent7"
        let incomplete = stockSymbolFixture(
            symbols: "<5>cmsy5<7>\(unavailable)<10>cmr10",
            body: #"$\typeout{SELECTED:\fontname\scriptfont2}x$"#
        )
        XCTAssertThrowsError(try compileStockSymbolFixture(incomplete)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported Latin Modern font " + unavailable))
        }

        // A missing extension stops during pickup, before the insufficient
        // symbol parameter can be diagnosed at the closing math shift.
        let unverifiedExtension = stockSymbolFixture(
            symbols: "<5>cmsy5<7>lmsy7<10>cmr10",
            extensions: "<5>cmex10<7>\(unavailable)<10>cmex10",
            body: "$x$"
        )
        XCTAssertThrowsError(try compileStockSymbolFixture(unverifiedExtension)) {
            XCTAssertTrue(String(describing: $0).contains("Unsupported Latin Modern font " + unavailable))
        }
    }

    func testMissingUnusedStyleStopsBeforeTheBodyAndDoesNotPublishTheFailedSelector() throws {
        let unavailable = "barenmissing7"
        let body = #"$\global\count200=123 x$"#
        let samples = [
            ("OMS/cmsy/m/n", stockSymbolFixture(symbols: "<5>cmsy5<7>\(unavailable)<10>cmsy10", body: body)),
            ("OMX/cmex/m/n", stockSymbolFixture(extensions: "<5>cmex10<7>s*[.8]\(unavailable)<10>cmex10", body: body)),
            ("OMS/cmsy/b/n", stockSymbolFixture(
                symbols: "<5>cmsy5<7>ssub*cmsy/b/n<10>cmsy10",
                preamble: #"\DeclareFontShape{OMS}{cmsy}{b}{n}{<->gen*barenmissing}{}"#, body: body)),
        ]
        for (face, source) in samples {
            let job = try probe(source, profile: .dvi)
            XCTAssertThrowsError(try job.run("main.tex"), face) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Unsupported Latin Modern font " + unavailable)
            }
            XCTAssertNotEqual(job.state.counts[200], 123)
            XCTAssertNil(job.mathFonts.installed.program)
            XCTAssertNil(job.mathFonts.lastSettings)
            XCTAssertNil(job.mathFonts.lastSizes)
            XCTAssertNil(job.selectedLatinFonts[NFSSSelectionKey(descriptor: face, size: 7 * 65_536)])
            XCTAssertFalse(job.fontIdentifiers.loaded.contains(face + "/7"))
            XCTAssertFalse(job.nfssFonts.physical.contains { $0.name == unavailable })
        }
    }

    func testMissingStockMetricDoesNotMaskSelectedUnsupportedDefaultOperatorMapping() throws {
        let unavailable = "barenmissing7"
        let missing = "<5>cmsy5<7>\(unavailable)<10>cmsy10"
        let unsupported = #"\DeclareFontShape{OT1}{cmr}{m}{n}{<5>cmr5<7>ntxsy7<10>cmr10}{}"#
        let supported = #"\DeclareFontShape{OT1}{cmr}{m}{n}{<5>cmr5<7>cmr7<10>cmr10}{}"#
        let body = #"$\global\count200=123 x$"#
        for engine in [BarenEngineProfile.dvi, .pdfTeX] {
            for symbols in [missing, "<5>cmsy5<7>cmsy7<10>cmsy10"] {
                let compound = stockSymbolFixture(symbols: symbols, preamble: unsupported, body: body)
                let job = try probe(compound, profile: engine)
                XCTAssertThrowsError(try job.run("main.tex")) {
                    XCTAssertEqual(($0 as? EngineDiagnostic)?.reason,
                                   "Unavailable NewTX font mapping: OT1/cmr/m/n -> ntxsy7")
                }
                let operatorKey = NFSSSelectionKey(descriptor: "OT1/cmr/m/n", size: 7 * 65_536)
                let symbolKey = NFSSSelectionKey(descriptor: "OMS/cmsy/m/n", size: 7 * 65_536)
                XCTAssertNil(job.selectedLatinFonts[operatorKey])
                if symbols == missing { XCTAssertNil(job.selectedLatinFonts[symbolKey]) }
                XCTAssertNil(job.mathFonts.installed.program)
                XCTAssertNotEqual(job.state.counts[200], 123)
            }
            let operatorKey = NFSSSelectionKey(descriptor: "OT1/cmr/m/n", size: 7 * 65_536)
            let stock = stockSymbolFixture(symbols: missing, preamble: supported, body: body)
            let job = try probe(stock, profile: engine)
            XCTAssertThrowsError(try job.run("main.tex")) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Unsupported Latin Modern font " + unavailable)
            }
            XCTAssertNil(job.selectedLatinFonts[NFSSSelectionKey(descriptor: "OMS/cmsy/m/n", size: 7 * 65_536)])
            XCTAssertNil(job.selectedLatinFonts[operatorKey])
            XCTAssertFalse(job.fontIdentifiers.loaded.contains("OT1/cmr/m/n/7"))
            XCTAssertNil(job.mathFonts.installed.program)
            XCTAssertNotEqual(job.state.counts[200], 123)

            // An already selected 7pt operator remains the physical owner
            // even if the live declaration now names an unsupported mapping.
            let warm = try probe(stockSymbolFixture(symbols: missing, preamble: unsupported, body: body), profile: engine)
            let cachedOperator = NFSSPhysicalFont(name: "cmr7", sizeSP: 7 * 65_536, hyphen: 45, skew: nil)
            try warm.cacheLatinFont(cachedOperator, for: operatorKey)
            XCTAssertThrowsError(try warm.run("main.tex")) {
                XCTAssertEqual(($0 as? BarenError)?.description, "Unsupported Latin Modern font " + unavailable)
            }
            XCTAssertEqual(warm.selectedLatinFonts[operatorKey], cachedOperator)
            XCTAssertFalse(warm.fontIdentifiers.loaded.contains("OT1/cmr/m/n/7"))
            XCTAssertNil(warm.mathFonts.installed.program)
            XCTAssertNotEqual(warm.state.counts[200], 123)
        }
    }

    func testUnusedMissingShapeOnlyMattersWhenSelectedAndNotAlreadyInstalled() throws {
        let missing = "<5>cmsy5<7>barenmissing7<10>cmsy10"
        XCTAssertNoThrow(try compileStockSymbolFixture(stockSymbolFixture(symbols: missing, body: "Text")))
        let warm = stockSymbolFixture(
            extensions: "<5>cmex10<7>cmex10<10>barenmissing10",
            body: #"$\typeout{PRELOADED:\fontname\textfont3}x$"#
        )
        XCTAssertEqual(try compileStockSymbolFixture(warm).document.messages, ["PRELOADED:cmex10"])
        let deferred = stockSymbolFixture(symbols: "<5>cmsy5<7>cmsy7<8>barenmissing8<10>cmsy10", body: "$x$")
        XCTAssertNoThrow(try compileStockSymbolFixture(deferred))
        let tail = stockSymbolFixture(extensions: "<5>cmexmissing5<7>cmex10<10>cmex10", body: "$ $")
        XCTAssertThrowsError(try compileStockSymbolFixture(tail)) {
            XCTAssertTrue(String(describing: $0).contains("Missing Computer Modern font: cmexmissing5"))
        }
        let unresolved = stockSymbolFixture(symbols: missing,
            preamble: #"\DeclareSymbolFont{operators}{OT1}{ztmcm}{m}{n}"#, body: "$x$")
        XCTAssertThrowsError(try compileStockSymbolFixture(unresolved)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable math font for family 0: OT1/ztmcm/m/n"))
        }
        let wrongFamily = stockSymbolFixture(symbols: "<5>cmsy5<7>ntxsy7<10>cmsy10", body: "$x$")
        XCTAssertThrowsError(try compileStockSymbolFixture(wrongFamily)) {
            XCTAssertTrue(String(describing: $0).contains("Unavailable NewTX font mapping: OMS/cmsy/m/n -> ntxsy7"))
        }
    }
}
