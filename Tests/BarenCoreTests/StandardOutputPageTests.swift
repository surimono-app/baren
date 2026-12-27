import Foundation
import XCTest
@testable import BarenCore

final class StandardOutputPageTests: XCTestCase {
    private let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/standard-output-page")

    private func compile(_ name: String, readerLayout: ReaderPageLayout? = nil,
                         profile: BarenEngineProfile = .standard,
                         transformSource: (String) -> String = { $0 }) throws -> PageDocument {
        let original = try String(contentsOf: fixtures.appendingPathComponent(name + ".tex"), encoding: .utf8)
        let source = transformSource(original).replacingOccurrences(of: #"\documentclass{article}"#, with: #"\documentclass{probe}"#)
        let initial = #"""
        \def\normalsize{\fontsize{10pt}{12pt}\selectfont}\normalsize\MakeRobust\normalsize
        \paperwidth=8.5in\paperheight=11in
        \textwidth=345pt\textheight=550pt\oddsidemargin=62pt\evensidemargin=62pt
        \topmargin=16pt\headheight=12pt\headsep=25pt\footskip=30pt\columnsep=10pt
        \parskip=0pt plus1pt\parindent=15pt\maxdepth=5pt
        \newcounter{section}
        \newcounter{subsection}[section]\newcounter{subsubsection}[subsection]
        \newcounter{paragraph}[subsubsection]\newcounter{subparagraph}[paragraph]
        \onecolumn\pagestyle{plain}
        """#
        return try Baren.compile(entry: "main.tex", files: ["main.tex": source, "probe.cls": initial],
                                 fontProfile: .computerModern, engineProfile: profile, readerLayout: readerLayout)
    }

    private func expected(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: fixtures.appendingPathComponent("expected.json"))
        let root = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        return (root["cases"] as! [String: [String: Any]])[name + ".tex"]!
    }

    private func check(_ name: String, pages: Int) throws {
        let result = try compile(name)
        let frozen = try expected(name)
        let prefix = frozen["tracePrefix"] as? String ?? "BAREN-MN:"
        XCTAssertEqual(result.pages.count, pages, name)
        XCTAssertEqual(result.messages.filter { $0.hasPrefix(prefix) }, frozen["trace"] as! [String], name)
    }

    func testLocalNormalFontHookWithScratchCountAliases() throws {
        let name = "output-font-local-count"
        let trace = try XCTUnwrap(expected(name)["trace"] as? [String])
        let original = #"\newcount\normalcalls"#
        let aliases = (25...28).map { #"\countdef\normalcalls=\#($0)\relax"# }
        let saved = #"\ExplSyntaxOn \let\normalcalls\l_tmpa_int \ExplSyntaxOff"#
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            for declaration in [original, saved] + aliases {
                let doc = try compile(name, profile: profile) { source in
                    XCTAssertTrue(source.contains(original))
                    return source.replacingOccurrences(of: original, with: declaration)
                }
                let label = "\(profile.rawValue) \(declaration)"
                XCTAssertEqual(doc.pages.count, 2, label)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BAREN-MN:") }, trace, label)
            }
        }
    }

    func testLocalNormalFontHookWithDirectScratchNames() throws {
        let name = "output-font-local-count"
        let trace = try XCTUnwrap(expected(name)["trace"] as? [String])
        let original = #"\newcount\normalcalls"#
        let begin = #"\begin{document}"#
        let registers = [#"\l_tmpa_int"#, #"\l_tmpb_int"#, #"\g_tmpa_int"#, #"\g_tmpb_int"#]
        for profile in [BarenEngineProfile.standard, .pdfTeX, .dvi, .pTeX, .upTeX] {
            for register in registers {
                let doc = try compile(name, profile: profile) { source in
                    XCTAssertTrue(source.contains(original) && source.contains(begin))
                    let changed = source.replacingOccurrences(of: original, with: #"\ExplSyntaxOn "#)
                        .replacingOccurrences(of: #"\normalcalls"#, with: register)
                        .replacingOccurrences(of: begin, with: #"\ExplSyntaxOff "# + begin)
                    XCTAssertTrue(changed.contains(#"\advance"# + register))
                    return changed
                }
                let label = "\(profile.rawValue) \(register)"
                XCTAssertEqual(doc.pages.count, 2, label)
                XCTAssertEqual(doc.messages.filter { $0.hasPrefix("BAREN-MN:") }, trace, label)
            }
        }
    }

    func testCurrentOutputDefinitionAndSavedAliasRestoreLocally() throws {
        try check("current-alias", pages: 3)
    }

    func testPhysicalCountersAdvanceBetweenBeforeAndLayersAndIgnoreFolioResets() throws {
        for columns in ["", #"\twocolumn"#] {
            let doc = try compile("current-alias") { _ in
                #"""
                \documentclass{article}\pagestyle{empty}\makeatletter
                \def\seen#1{\typeout{PFX:#1/\thepage/\the\ReadonlyShipoutCounter/\thetotalpages/\number\value{totalpages}}}
                \typeout{PFX:\meaning\ReadonlyShipoutCounter/\meaning\c@totalpages}
                \AddToHook{shipout/before}{\seen{before}}
                \AddToHook{shipout/foreground}{\seen{layer}}
                \AddToHook{shipout}{\seen{do}}\AddToHook{shipout/after}{\seen{after}}
                \AddToHook{enddocument/afterlastpage}{\seen{last}}
                \begin{document}\#(columns)\setcounter{page}{8}\seen{start}
                \noindent X\write16{PFX:write/\the\ReadonlyShipoutCounter/\thetotalpages}\par
                \clearpage\seen{body}\setcounter{page}{1}\noindent Y.\end{document}
                """#
            }
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") }, [
                #"PFX:\count176/\count177"#, "PFX:start/8/0/0/0", "PFX:before/8/0/0/0",
                "PFX:layer/8/1/1/1", "PFX:do/8/1/1/1", "PFX:write/1/1", "PFX:after/8/1/1/1",
                "PFX:body/9/1/1/1", "PFX:before/1/1/1/1", "PFX:layer/1/2/2/2",
                "PFX:do/1/2/2/2", "PFX:after/1/2/2/2", "PFX:last/2/2/2/2"
            ], columns)
        }
    }

    func testPhysicalCounterWriteFollowsThePrecedingBreak() throws {
        let doc = try compile("current-alias") { _ in
            #"""
            \documentclass{article}\pagestyle{empty}
            \AddToHook{shipout/after}{\typeout{COUNT:\the\ReadonlyShipoutCounter/\thetotalpages}}
            \begin{document}A\newpage\setcounter{totalpages}{10}\typeout{COUNT:body/\thetotalpages}
            B\end{document}
            """#
        }
        XCTAssertEqual(doc.messages.filter { $0.hasPrefix("COUNT:") },
                       ["COUNT:1/1", "COUNT:body/10", "COUNT:2/11"])
    }

    func testPhysicalShipoutBoxIsNotAnEmptyScratchRegister() throws {
        for action in [#"\ifvoid\ShipoutBox\fi"#, #"\typeout{\the\wd\ShipoutBox}"#,
                       #"\copy44"#, #"\setbox\ShipoutBox=\hbox{}"#, #"\unvbox\ShipoutBox"#] {
            XCTAssertThrowsError(try compile("hook-next-use") { _ in
                #"\documentclass{article}\AddToHook{shipout/before}{"# + action + #"}\begin{document}A\end{document}"#
            }) { error in
                XCTAssertTrue(String(describing: error).contains("physical shipout box"), String(describing: error))
            }
        }
    }

    func testFinalLayerDoesNotExposeTemporaryBoxBadness() throws {
        try check("unsupported-lastpage-hook", pages: 1)
        XCTAssertThrowsError(try compile("current-alias") { _ in
            #"""
            \documentclass{article}\AddToHook{shipout/lastpage}{\hbox to1pt{xxxx}}
            \begin{document}\noindent A\write16{SHIP-BAD:\the\badness}\par\end{document}
            """#
        }) {
            XCTAssertTrue(String(describing: $0).contains("standard physical page packing"), String(describing: $0))
        }
    }

    func testEarlierAuxiliaryTargetMovesToTheFinalPageOnTheNextPass() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}\AddToHook{shipout/lastpage}{L}
        \begin{document}A\newpage B\end{document}
        """#
        let files = ["main.tex": source, "main.aux": "\\gdef \\@abspage@last{1}\n"]
        let result = try Baren.compileProject(entry: "main.tex", files: files,
                                              maxPasses: 4, fontProfile: .computerModern)
        XCTAssertEqual(result.auxiliary.passes, 2)
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["A", "BL"])
        let report = try TeXEngine.inspect(entry: "main.tex", files: files, fontProfile: .computerModern) { _ in .stop }
        XCTAssertEqual(report.status, .failed)
        XCTAssertTrue(report.diagnostics.last?.reason.contains("another auxiliary pass") == true)
    }

    func testFinalLayerUsesTheBackendOriginAfterForegroundAndBeforeShipout() throws {
        for finish in ["", #"\clearpage"#] {
            let doc = try compile("current-alias") { _ in
                #"""
                \documentclass{article}\pagestyle{empty}\unitlength=3pt
                \AddToHook{shipout/foreground}{\typeout{PFX:F\thepage}\put(1,-3){F}}
                \AddToHook{shipout/background}{\typeout{PFX:B\thepage}\put(2,-6){G}}
                \AddToHook{shipout/lastpage}{\typeout{PFX:L\thepage/\the\unitlength}%
                   \setbox0=\hbox{H\penalty10000\ Y}\kern12.5pt L}
                \AddToHook{shipout}{\typeout{PFX:S\thepage}}
                \begin{document}\setcounter{page}{8}\noindent A\newpage\noindent B\par\#(finish)\end{document}
                """#
            }
            XCTAssertEqual(doc.messages.filter { $0.hasPrefix("PFX:") },
                           ["PFX:F8", "PFX:B8", "PFX:S8", "PFX:F9", "PFX:B9", "PFX:L9/3.0pt", "PFX:S9"])
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["GAF", "GBFL"])
            let final = try XCTUnwrap(doc.pages.last?.runs.last)
            XCTAssertEqual(final.xSP, 4_736_287 + 819_200)
            XCTAssertEqual(final.ySP, 4_736_287)
        }
    }

    func testMissedFinalLayerCannotBeReturnedAsASuccess() throws {
        let source = #"""
        \documentclass{baren}\pagestyle{empty}
        \AddToHook{shipout/lastpage}{L}
        \begin{document}A\clearpage\end{document}
        """#
        for (setup, limit) in [("", 1), (#"\nofiles"#, 4)] {
            let input = source.replacingOccurrences(of: #"\pagestyle"#, with: setup + #"\pagestyle"#)
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", files: ["main.tex": input],
                                                         maxPasses: limit, fontProfile: .computerModern)) {
                XCTAssertTrue(String(describing: $0).contains("another auxiliary pass"), String(describing: $0))
            }
        }
        let result = try Baren.compileProject(entry: "main.tex", files: ["main.tex": source],
                                              maxPasses: 4, fontProfile: .computerModern)
        XCTAssertEqual(result.auxiliary.passes, 2)
        XCTAssertEqual(result.auxiliary.status, .stable)
        XCTAssertEqual(result.document.pages.map { $0.runs.map(\.text).joined() }, ["AL"])
    }

    func testNextUseHooksWaitForPhysicalShipoutAndRunOnce() throws {
        try check("hook-next-use", pages: 2)
    }

    func testNonpaintingBackgroundAndForegroundActionsRun() throws {
        for name in ["unsupported-foreground-from-before", "unsupported-background-hook"] {
            try check(name, pages: 1)
        }
    }

    func testEmptyPictureLayerRetainsAllBoxAndColorGroups() throws {
        try check("layer-empty-put", pages: 2)
        for name in ["01-layer-groups-and-registers", "02-layer-four-aftergroups",
                     "03-layer-order-and-local-state", "04-layer-next-use-from-next-use",
                     "05-layer-clear-next-use", "06-layer-registration-order"] {
            let pages = ["04-layer-next-use-from-next-use", "05-layer-clear-next-use", "06-layer-registration-order"].contains(name) ? 2 : 1
            try check("layer-review-" + name, pages: pages)
        }
    }

    func testLayerUsesTheReservedFormatBoxWithoutAllocatingAnotherRegister() throws {
        try check("layer-register-allocation", pages: 1)
    }

    func testZeroWidthAndAftergroupTextArePaintedAtTheLayerOrigin() throws {
        // LaTeX DVI. An inch is truncated in the -1in kern and rounded
        // in the physical origin, leaving one sp on each axis.
        for (name, x) in [("layer-zero-width-ink", 1), ("layer-aftergroup-ink", -491520)] {
            let page = try XCTUnwrap(compile(name).pages.first)
            XCTAssertEqual(page.runs.map(\.text), ["X", "A", "1"])
            XCTAssertEqual(page.runs.first?.xSP, Int64(x))
            XCTAssertEqual(page.runs.first?.ySP, 1)
            XCTAssertEqual(page.runs[1].xSP, 9782559)
            XCTAssertEqual(page.runs[1].ySP, 8865055)
        }
    }

    func testOverlaysWrapEachPhysicalPageOnceAndRespectOffsets() throws {
        let doc = try compile("layer-zero-width-ink") { _ in
            #"""
            \documentclass{article}\pagestyle{empty}\hoffset=2.5pt\voffset=-1.8pt
            \AddToHook{shipout/background}{\put(12,-34){G}}
            \AddToHookNext{shipout/foreground}{\put(57,-80){Z}}
            \begin{document}\twocolumn\noindent A\newpage B\newpage C\newpage D\end{document}
            """#
        }
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["GABZ", "GCD"])
        for page in doc.pages {
            XCTAssertEqual(page.runs.first?.xSP, 950273)
            XCTAssertEqual(page.runs.first?.ySP, 2110260)
        }
    }

    func testBackgroundAndForegroundWrapBodyRulesAndTerminalFloatPages() throws {
        let doc = try compile("layer-zero-width-ink") { _ in
            #"""
            \documentclass{article}\makeatletter\pagestyle{empty}
            \newcounter{figure}\def\ftype@figure{1}\def\fps@figure{tbp}
            \newenvironment{figure}{\@float{figure}}{\end@float}
            \AddToHook{shipout/background}{G}
            \AddToHook{shipout/foreground}{Z}
            \begin{document}\noindent A\vrule width1pt height3pt depth0pt B\par
            \begin{figure}[p]\noindent X\par\end{figure}\end{document}
            """#
        }
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["GABZ", "GXZ"])
        XCTAssertEqual(doc.pages.first?.paintOrder?.map(\.kind), ["run", "run", "rule", "run", "run"])
    }

    func testGlobalLayerVBoxSurvivesCopiesReplacementsAndUnboxing() throws {
        // The foreground hook executes first but its contents paint last.
        // The body can still use the previous page's box before the hook runs.
        for (use, expected) in [(#"\noindent B\copy\rulerbox\par"#, "2XB1X"),
                                (#"\unvcopy\rulerbox\noindent B\par"#, "2X1XB"),
                                (#"\unvbox\rulerbox\noindent B\par"#, "2X1XB")] {
            let doc = try compile("layer-global-box") { _ in
                #"""
                \documentclass{article}\pagestyle{empty}\newbox\rulerbox
                \AddToHook{shipout/foreground}{\global\setbox\rulerbox=\vbox{%
                  \offinterlineskip\hbox{\thepage}\kern2pt\hbox{X}}}
                \AddToHook{shipout/background}{\copy\rulerbox}
                \begin{document}\noindent A\newpage\#(use)\end{document}
                """#
            }
            XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["1XA", expected])
        }
    }

    func testLayerBoxKeepsDescendantsAndDoesNotPublishDiscardedLocalBoxes() throws {
        let doc = try compile("layer-global-box") { _ in
            #"""
            \documentclass{article}\pagestyle{empty}\newbox\rulerbox\newbox\insidebox
            \AddToHookNext{shipout/background}{%
              \setbox\insidebox=\hbox{S}%
              \global\setbox\rulerbox=\vbox{\copy\insidebox\box\insidebox}\copy\rulerbox}
            \begin{document}\noindent A\newpage
            \unvcopy\rulerbox\noindent B\ifvoid\insidebox\else BAD\fi\par\end{document}
            """#
        }
        XCTAssertEqual(doc.pages.map { $0.runs.map(\.text).joined() }, ["SSA", "SSB"])
        let empty = try compile("layer-global-box") { _ in
            #"""
            \documentclass{article}\pagestyle{empty}\newbox\keep
            \AddToHookNext{shipout/background}{\global\setbox\keep=\vbox{}}
            \begin{document}\noindent A\newpage\unvcopy\keep\noindent
            \ifvbox\keep B\else BAD\fi\end{document}
            """#
        }
        XCTAssertEqual(empty.pages.map { $0.runs.map(\.text).joined() }, ["A", "B"])
        for body in [#"\hbox{X}\write16{later}"#, #"\hbox{X\write16{later}}"#,
                     #"\hbox{X}\mark{M}"#, #"\hrule\hbox{X}"#] {
            XCTAssertThrowsError(try compile("layer-global-box") { _ in
                #"""
                \documentclass{article}\newbox\keep
                \AddToHook{shipout/background}{\global\setbox\keep=\vbox{\#(body)}}
                \begin{document}A\end{document}
                """#
            }) { error in
                XCTAssertTrue(String(describing: error).contains("Painted or observable material"), "\(body): \(error)")
            }
        }
    }

    func testUnsupportedLayerEffectsRemainExplicitBoundaries() throws {
        for name in ["layer-rule", "layer-delayed-write", "layer-save-position",
                     "layer-global-dimension", "layer-global-layout-binding", "layer-global-box"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testPGFSetupDeclarationsKeepTheirIdentityAndOrder() throws {
        try check("layer-pgf-prologs-exact", pages: 1)
        try check("layer-pgf-prologs-repeated-exact", pages: 2)
        XCTAssertEqual(try compile("layer-pgf-prologs-exact").dviPGFPrologs, Array(0..<20))
        XCTAssertEqual(try compile("layer-pgf-prologs-repeated-exact").dviPGFPrologs, [18, 18, 18, 18])
        for name in ["layer-pgf-prologs", "layer-pgf-prologs-repeated", "layer-pgf-prolog-mutated", "layer-pgf-prolog-appended", "layer-pgf-prolog-unknown", "layer-pgf-prolog-whitespace"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testOnlyShippedSetupDeclarationsReachTheDVIProlog() throws {
        for name in ["layer-pgf-discarded-box", "layer-pgf-unplaced-leaders"] {
            try check(name, pages: 1)
            XCTAssertTrue(try compile(name).dviPGFPrologs?.isEmpty != false, name)
        }
        try check("layer-pgf-copied-boxes", pages: 1)
        XCTAssertEqual(try compile("layer-pgf-copied-boxes").dviPGFPrologs, [18, 0, 18])
        try check("layer-pgf-foreground-background-order", pages: 1)
        XCTAssertEqual(try compile("layer-pgf-foreground-background-order").dviPGFPrologs, [1, 0])
    }

    func testEmptyClearpageDoesNotRunPhysicalOutputCallbacks() throws {
        try check("empty-output", pages: 0)
    }

    func testShipoutHooksShareLocalsAndRestoreBeforeCounterAndTail() throws {
        try check("hook-scopes", pages: 1)
    }

    func testWrapperPrefixLocalsReachWritesAndRestoreOutsideOutput() throws {
        try check("prefix-tail-scopes", pages: 1)
    }

    func testOneExpansionOfClearpageCanBeCapturedBeforeWrapping() throws {
        try check("clearpage-captured-wrapper", pages: 2)
    }

    func testSavedClearpageRetainsItsOperationAfterPublicRedefinition() throws {
        try check("clearpage-saved-alias", pages: 2)
    }

    func testBeforeHookCanRemoveFirstPageCodeBeforeItsInvocation() throws {
        try check("firstpage-remove-from-before", pages: 2)
        try check("firstpage-add-header-from-before", pages: 2)
    }

    func testGenericShipoutHookRunsAfterBeforeAndBeforeDelayedWrites() throws {
        try check("shipout-generic-order", pages: 2)
    }

    func testCurrentPageCounterWrappersExecuteTheirStateActions() throws {
        try check("unsupported-stepcounter-wrapper", pages: 1)
        try check("unsupported-addtocounter-wrapper", pages: 1)
    }

    func testImmediateWritePreservesCurrentProtectionDuringOutput() throws {
        try check("immediate-protection", pages: 1)
        try check("protection-kernel-boundaries", pages: 1)
    }

    func testWrappedOutputRetainsObservableFirstmarkAliasAndRestoresIt() throws {
        try check("firstmark-tail-alias", pages: 1)
        try check("mark-meaning-tokens", pages: 2)
    }

    func testHookOrderingWarningsRunOncePerUnchangedConfiguration() throws {
        for name in ["hook-warning-once", "hook-warning-invalidate"] {
            try check(name, pages: 3)
            let result = try compile(name)
            XCTAssertEqual(result.messages.filter { $0.contains("Incompatible LaTeX hook labels in ") }.count,
                           try expected(name)["incompatibleWarningCount"] as! Int)
        }
    }

    func testStandardOutputRestoresKernelStateAroundHooks() throws {
        for name in ["output-state-active-space-state", "output-state-colht-reset",
                     "output-state-everypar-reset", "output-state-newlist-mutated-in-before",
                     "output-state-newlist-state", "output-state-nobreak-state",
                     "output-state-protection-aftergroup", "output-state-typeset-protect-global",
                     "output-state-body-parameters", "output-state-accent-alias-initial"] {
            try check(name, pages: 1)
        }
    }

    func testOutputFontCacheOverridesCannotChangeDrawingOrDropCallbacksSilently() throws {
        for name in ["font-cache-normal-override", "font-cache-live-callback",
                     "font-cache-spelled-live-callback", "font-cache-normalized-live-callback",
                     "font-cache-explicit-relax", "font-cache-explicit-undefined",
                     "font-cache-saved-restore"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }

    func testFontCacheLookupsAndLocalRestorationPreserveOriginalDrawing() throws {
        for name in ["font-cache-lookups-and-scopes", "font-cache-unused-key", "font-cache-suppressed-resets"] {
            try check(name, pages: 1)
        }
        let reader = ReaderPageLayout(paperWidthMM: 105, paperHeightMM: 148,
                                      marginsMM: .init(top: 12, right: 10, bottom: 15, left: 12),
                                      textScalePercent: 137)
        for layout in [nil, reader] {
            let scoped = try compile("font-cache-lookups-and-scopes", readerLayout: layout)
            let unused = try compile("font-cache-unused-key", readerLayout: layout)
            let suppressed = try compile("font-cache-suppressed-resets", readerLayout: layout)
            XCTAssertEqual(try scoped.classicDVI(), try unused.classicDVI())
            XCTAssertEqual(try suppressed.classicDVI(), try unused.classicDVI())
        }
    }

    func testGlobalFontCacheRestorationCannotHideAnExplicitOverride() throws {
        let name = "font-cache-saved-restore"
        let diagnostic = try expected(name)["diagnostic"] as! String
        XCTAssertThrowsError(try compile(name, transformSource: { source in
            source.replacingOccurrences(of:
                #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#,
                with: #"\begingroup\expandafter\let\csname OT1/cmr/m/n/10\endcsname\relax"#)
                .replacingOccurrences(of:
                    #"\expandafter\let\csname OT1/cmr/m/n/10\endcsname\savedcache"#,
                    with: #"\global\expandafter\let\csname OT1/cmr/m/n/10\endcsname\savedcache\endgroup"#)
        })) { error in
            XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
        }
    }

    func testOrdinaryFontSizesKeepTheNormalSizeFolioAndReuseLoadedInstances() throws {
        try check("font-cache-normal-sizes", pages: 4)
        let result = try compile("font-cache-normal-sizes")
        let body = result.pages.flatMap(\.runs).filter { $0.role == "body" }
        let folios = result.pages.flatMap(\.runs).filter { $0.role == "footer" }
        XCTAssertEqual(body.map(\.text), ["A", "B", "C", "D"])
        XCTAssertEqual(body.map(\.sizeSP), [655360, 786432, 655360, 943718])
        XCTAssertEqual(folios.map(\.text), ["1", "2", "3", "4"])
        XCTAssertEqual(folios.map(\.sizeSP), [655360, 655360, 655360, 655360])
        XCTAssertEqual(folios.map(\.advanceSP), [327681, 327681, 327681, 327681])
    }

    func testUnsupportedOutputChangesFailWithoutClaimingCompatibility() throws {
        for name in ["unsupported-suppressed-shipout", "unsupported-duplicate-shipout", "unsupported-hook-write",
                     "unsupported-selectfont", "unsupported-globaldefs", "unsupported-output-text",
                     "unsupported-clearpage-newpage", "unsupported-firstpage-added-from-before",
                     "unsupported-explicit-shipout", "invalid-output-group-reopen",
                     "unsupported-before-afterassignment", "unsupported-generic-afterassignment",
                     "unsupported-after-afterassignment", "invalid-before-magnification",
                     "unsupported-protection-helper",
                     "output-state-normalsfcodes-current", "output-state-parboxrestore-current",
                     "output-state-resetactivechars-current", "output-state-resetfont-current",
                     "output-state-sloppy-current", "output-state-normalsize-current",
                     "output-state-normalfont-implementation-current",
                     "output-state-normalsize-implementation-current"] {
            let diagnostic = try expected(name)["diagnostic"] as! String
            XCTAssertThrowsError(try compile(name), name) { error in
                XCTAssertTrue(String(describing: error).contains(diagnostic), String(describing: error))
            }
        }
    }
}
