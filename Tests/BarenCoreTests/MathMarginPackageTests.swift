import Foundation
import XCTest
@testable import BarenCore

final class MathMarginPackageTests: XCTestCase {
    // Compare with latex DVI positions relative to X on the next line.
    // Load the packages to exercise mathchoice, NFSS, scripts and
    // delimiter sizing through the actual macros.
    private func check(_ text: String, offsets: [Int64], extraCodes: String = "",
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = #"""
        \documentclass{article}\usepackage{amsmath,amssymb}\pagestyle{empty}
        \font\smallroman=cmr7 \font\mathbold=cmbx10
        \begin{document}
        \lpcode\smallroman50=275 \rpcode\smallroman50=325
        \lpcode\mathbold120=150 \rpcode\mathbold120=225
        \lpcode\font49=120 \lpcode\font53=240 \rpcode\font50=220 \#(extraCodes)
        \sffamily
        \lpcode\font65=125 \rpcode\font46=200
        \pdffontexpand\font 20 20 1 autoexpand\relax
        \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=44pt
        \spaceskip=3pt plus14pt minus 1pt \parfillskip=0pt \parindent=0pt
        \noindent \#(text)\par
        \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
        \end{document}
        """#
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile).document
            XCTAssertEqual(doc.pages.count, 1, file: file, line: line)
            let runs = try XCTUnwrap(doc.pages.first).runs
            let last = try XCTUnwrap(runs.last)
            XCTAssertEqual(last.text, "X", file: file, line: line)
            XCTAssertEqual(runs.dropLast().map { $0.xSP - last.xSP }, offsets, text, file: file, line: line)
        }
    }

    func testPackedBoldSymbolsAndSizedDelimiters() throws {
        try check(#"$\boldsymbol{\eta}$ A."#, offsets: [0, 2383324, 2828970])
        try check(#"${\boldsymbol\eta}_i$ A."#, offsets: [0, 417488, 2383324, 2828970])
        try check(#"A ${\boldsymbol\sigma}_i^2$"#, offsets: [-81920, 2115812, 2589581, 2589581])
        try check(#"$\big[x\big]$ A."#, offsets: [0, 273068, 647624, 2383324, 2828970])
        try check(#"A $\big[x_2,y^2\big]^2$"#, offsets: [-81920, 614592, 887660, 1262216, 1556219,
                                                       1847488, 2192312, 2486315, 2759383])
    }

    func testSmashedRelationKeepsTheFixedMathEdgeInEveryStyle() throws {
        try check(#"$\relbar$ A."#, offsets: [0, 2383324, 2828970])
        try check(#"A $\relbar$"#, offsets: [-81920, 2373858])
        try check(#"A $\relbar^2$"#, offsets: [-81920, 2249657, 2759383])
        try check(#"A ${\relbar}_2$"#, offsets: [-81920, 2249657, 2759383])
        try check(#"A $1\relbar 2$"#, offsets: [-81920, 1231857, 1874947, 2700082])
        try check(#"$\big[\relbar\big]$ A."#, offsets: [0, 564023, 1364704, 2383324, 2828970])
        XCTAssertThrowsError(try check(#"A ${\smash{2}}$"#, offsets: [])) {
            XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
        }
    }

    func testLargeOperatorMarginFollowsStyleAndLimitPlacement() throws {
        try check(#"$\sum$ A."#, offsets: [0, 2383324, 2828970])
        try check(#"A $\sum^2$"#, offsets: [-81920, 2067612, 2759383])
        try check(#"A $\sum_2$"#, offsets: [-81920, 2067612, 2759383])
        try check(#"A $\sum\limits^2$"#, offsets: [-81920, 2407081, 2191813])
        try check(#"A $\displaystyle\sum^2$"#, offsets: [-81920, 2279650, 1936951])
        try check(#"A $\displaystyle\sum\nolimits^2$"#, offsets: [-81920, 1812750, 2759383])
        try check(#"A $\prod^2$"#, offsets: [-81920, 2140430, 2759383])
        try check(#"A $\int\limits^2$"#, offsets: [-81920, 2598229, 2446677])
        try check(#"A ${\sum\limits^2}$"#, offsets: [-81920, 2407081, 2191813])
        try check(#"A $1_{\sum^2}$"#, offsets: [-81920, 1716673, 2044354, 2595040])
    }

    func testLargeOperatorRequiresAFixedExtensionFamilyAndKnownStyle() throws {
        let op = MathItem.largeOperator(try XCTUnwrap(LargeMathOperator.named["sum"]), .automatic)
        let script = MathItem.symbol(MathSymbol(code: 50, text: "2"))
        let sum = MathItem.scripts(op, upper: script, lower: nil)
        var changed = MathParameters(usesComputerModern: true)
        changed.familyFaces[3] = "OT1/cmr/m/n"
        for (item, style) in [(op, MathStyle.text), (sum, .text), (sum, .display)] {
            let breaks = InlineMathBreaks(parameters: changed)
            breaks.appendNucleus(item, style: style)
            XCTAssertNil(breaks.marginEdges)
        }
        var mixed = MathParameters(usesComputerModern: true)
        let ext = NFSSPhysicalFont(name: "cmex10", sizeSP: 655360, hyphen: 45, skew: nil)
        let text = NFSSPhysicalFont(name: "cmr7", sizeSP: 458752, hyphen: 45, skew: nil)
        mixed.declaredFonts[FontIdentifiers.stockExtensionFace] = NFSSMathFonts(text: ext, script: text, scriptscript: ext)
        let child = InlineMathBreaks(parameters: mixed)
        child.appendNucleus(op, style: .script)
        XCTAssertNil(child.marginEdges)
        let stock = InlineMathBreaks()
        stock.appendNucleus(.group([.style(.display), sum]), style: .text)
        XCTAssertNil(stock.marginEdges)
    }

    func testOperatorNameRetainsItsEdgesAndSideScripts() throws {
        try check(#"$\operatorname{diag}$ A."#, offsets: [0, 364090, 546135, 873816, 2383324, 2828970])
        try check(#"$\operatorname{12}$ A."#, offsets: [-78643, 249038, 2383324, 2828970])
        try check(#"A $\operatorname{12}$"#, offsets: [-81920, 2372401, 2700082])
        try check(#"A $\operatorname{max}_2$"#, offsets: [-81920, 1539681, 2085816, 2413497, 2759383])
        try check(#"A $\operatorname{f}_1^2$"#, offsets: [-81920, 2338358, 2589581, 2589581])
        try check(#"A $\mathop{2}\nolimits^2$"#, offsets: [-81920, 2431702, 2759383])
        try check(#"A $\mathop{\mathrm f}\nolimits$"#, offsets: [-81920, 2960042], extraCodes: #"\rpcode\font102=500"#)
        try check(#"A $\mathop f\nolimits$"#, offsets: [-81920, 2492186])
        for formula in [#"\mathop{\hskip0pt x}\nolimits"#, #"\mathop{\mkern0mu 1}\nolimits"#,
                        #"\operatorname*{max}_2"#, #"\mathop{1}\limits^2"#] {
            XCTAssertThrowsError(try check("A $\(formula)$", offsets: [])) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testOperatorEdgesRejectUnknownPlacementAndNonzeroLeadingKern() {
        let symbol = MathItem.symbol(MathSymbol(code: 49, text: "1"))
        func accepts(_ items: [MathItem], _ placement: LimitPlacement) -> Bool {
            var row = InlineMathEdges()
            return row.append(.operatorNucleus(.group(items), placement), first: true)
        }
        XCTAssertTrue(accepts([.space(.fixed(0)), symbol], .side))
        XCTAssertFalse(accepts([.space(.fixed(0))], .side))
        XCTAssertFalse(accepts([.space(.fixed(1)), symbol], .side))
        XCTAssertFalse(accepts([symbol], .stacked))
        XCTAssertFalse(accepts([symbol], .automatic))
    }

    func testInternalSpaceKeepsTheTwoExposedCharacters() throws {
        try check(#"$1\,2$ A."#, offsets: [-78643, 358262, 2383324, 2828970])
        try check(#"A $1\!2$"#, offsets: [-81920, 2481625, 2700082])
        try check(#"$1\,\,2$ A."#, offsets: [-78643, 467486, 2383324, 2828970])
        try check(#"A $1_{m\,2}$"#, offsets: [-81920, 1877146, 2204827, 2759383])
        try check(#"A $\pi_{m\,h}=2$"#, offsets: [-81920, 558556, 932129, 1486685, 2008316, 2700082])
        try check(#"A $1\quad 2$"#, offsets: [-81920, 1717040, 2700082])
        // The surrounding line adjusts explicit math glue. An infinite
        // stretch absorbs all the shortfall before any font expansion.
        try check(#"A $1\;2$ B."#, offsets: [-81920, 919025, 1499985, 2383324, 2828970])
        try check(#"A $1\hskip0pt plus1fil 2$ B."#, offsets: [-81920, 551596, 1871414, 2395703, 2832611])
        try check(#"A $1\mskip3mu plus4mu minus1mu 2$"#, offsets: [-81920, 2029714, 2700082])
    }

    func testSpaceAfterAnAutomaticMathPenaltyKeepsBothExposedEdges() throws {
        try check(#"A $1=\;2$"#, offsets: [-81920, 1034210, 1638046, 2700082])
        try check(#"$1+\;2$ A."#, offsets: [-78643, 431334, 1397056, 2383324, 2828970])
        try check(#"A $1=\!2$"#, offsets: [-81920, 1310030, 1968645, 2700082])
        try check(#"A $1=\kern2pt2$"#, offsets: [-81920, 1138048, 1762506, 2700082])
        try check(#"A $1=\;\;2$"#, offsets: [-81920, 880314, 1453585, 2700082])
        try check(#"A $1=\kern1pt\;2$"#, offsets: [-81920, 993143, 1588823, 2700082])
        // In both examples the continuation moves to a new line. Its
        // first glyph must not inherit the discardable spacing.
        try check(#"A $\big[\delta\mid\;\relbar\big]$ B."#,
                  offsets: [-81920, 1703347, 1976415, 2701539, 0, 894060, 2383324, 2828970])
        try check(#"A $12=\;12=\,12$ B."#,
                  offsets: [-81920, 1374715, 1702396, 2373858, -78643, 249038, 758759,
                            1559749, 1887430, 2408082, 2836252])
        for text in [#"A $\;1$"#, #"A $1=\;$"#, #"A $1\penalty10\;2$"#,
                     #"A $1=\;\penalty10000\;2$"#] {
            XCTAssertThrowsError(try check(text, offsets: [])) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testUnconfirmedSpaceIsLocalToOneMathSegment() {
        let symbol = MathItem.symbol(MathSymbol(code: 49, text: "1"))
        let space = MathItem.space(.fixed(7))
        let breaks = InlineMathBreaks()
        breaks.appendNucleus(symbol, style: .text)
        breaks.noteSpace()
        breaks.finish(MathBox(), penalty: 500)
        breaks.appendNucleus(symbol, style: .text)
        breaks.finish(MathBox(), penalty: 500)
        breaks.noteSpace()
        breaks.appendNucleus(symbol, style: .text)
        breaks.finish(MathBox(), penalty: nil)
        XCTAssertEqual(breaks.segments.map { $0.marginEdges != nil }, [false, true, false])
        var row = InlineMathEdges()
        XCTAssertFalse(row.append(.group([symbol, space]), first: true))
        XCTAssertFalse(row.append(.group([space, symbol]), first: true))
        XCTAssertFalse(row.append(.group([symbol, .penalty(0), space, symbol]), first: true))
    }

    func testAccentHidesItsNucleusAndOnlyTheScriptsItAbsorbs() throws {
        try check(#"$\tilde{12}$ A."#, offsets: [163841, 0, 327681, 2383324, 2828970])
        try check(#"A $\vec{2}$"#, offsets: [-81920, 2505500, 2555903])
        try check(#"A $\hat{1}_2$"#, offsets: [-81920, 2261900, 2261900, 2589581])
        try check(#"A $\tilde{2}^2$"#, offsets: [-81920, 2261900, 2261900, 2589581])
        try check(#"A $\tilde{1}_2^2$"#, offsets: [-81920, 2261900, 2261900, 2589581, 2589581])
        try check(#"A $\hat{12}_2$"#, offsets: [-81920, 2267862, 2104021, 2431702, 2759383])
        try check(#"A $\hat{\hat{1}}^2$"#, offsets: [-81920, 2431702, 2431702, 2431702, 2759383])
        try check(#"A $\Tilde{\boldsymbol\eta}_2$"#, offsets: [-81920, 2386799, 2341895, 2759383])
        try check(#"A $\Tilde{\boldsymbol\Lambda}_m$"#, offsets: [-81920, 1957962, 1857839, 2385765])
    }

    func testOrdinaryCharacterUnderAccentRetainsSkewAndScriptPlacement() throws {
        try check(#"A $\hat{\mathord{1}}_2$"#, offsets: [-81920, 2261900, 2261900, 2589581])
        try check(#"A $\tilde{\mathord{x}}^2$"#, offsets: [-81920, 2256668, 2215025, 2589581])
        try check(#"A $\hat{\mathbf{1}}_2$"#, offsets: [-81920, 2237326, 2212751, 2589581])
        try check(#"A $\hat{\mathbin{1}}_2$"#, offsets: [-81920, 2431702, 2431702, 2759383])
        try check(#"A $\hat{\,1}_2$"#, offsets: [-81920, 2377090, 2431702, 2759383])
    }

    func testExplicitOrdinaryFieldPassesAnAccentAndItsExistingScriptThrough() throws {
        try check(#"A $\mathord{x}$"#, offsets: [-81920, 2509028])
        try check(#"A \hbox{${}^{\mathord{1}}$}"#, offsets: [-81920, 2589581])
        try check(#"A \hbox{${}^{\mathord{2}}$}"#, offsets: [-81920, 2759383])
        // An unboxed empty nucleus has no verified expansion boundary.
        XCTAssertThrowsError(try check(#"A ${}^{\mathord{1}}$"#, offsets: [])) {
            XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
        }
        try check(#"A $\mathord{\hat{x}}^2$"#, offsets: [-81920, 2256668, 2215025, 2589581])
        try check(#"A $\mathord{\tilde 1^2}_2$"#, offsets: [-81920, 2261900, 2261900, 2589581, 2589581])
        try check(#"A $\hat{\mathord{x^2}}^2$"#, offsets: [-81920, 2261263, 2090824, 2465380, 2759383])
    }

    func testSmallCapsHboxRetainsBothEdgeCodesButNotTheOuterExpansionRate() throws {
        func setup(_ face: String) -> String {
            #"\font\F=\#(face) at 10pt \lpcode\F99=125 \rpcode\F112=200 \pdffontexpand\F 20 20 1 autoexpand\relax"#
        }
        let palatino = setup("pplrc8t")
        try check(#"$\hbox{\F cusp}$ A."#, offsets: [-81920, 322431, 762831, 1070847, 2383324, 2828970],
                  extraCodes: palatino)
        try check(#"A $\hbox{\F cusp}$"#, offsets: [-81920, 1512585, 1916936, 2357336, 2665352], extraCodes: palatino)
        try check(#"A $\raise1pt\hbox{\F cusp}$"#, offsets: [-81920, 1512585, 1916936, 2357336, 2665352],
                  extraCodes: palatino)
        try check(#"A $\hbox{\F cusp}$"#, offsets: [-81920, 1381513, 1785864, 2226264, 2534280],
                  extraCodes: #"\font\F=pplrc8t at 10pt \pdffontexpand\F 20 20 1 autoexpand\relax"#)
        try check(#"A $\hbox{\F cusp}^2$"#, offsets: [-81920, 1257312, 1661663, 2102063, 2410079, 2759383],
                  extraCodes: palatino)
        try check(#"A $a_{\hbox{\F cusp}}$"#, offsets: [-81920, 1133401, 1479817, 1884168, 2324568, 2632584],
                  extraCodes: palatino)
        try check(#"$\hbox{\F cusp}$ A."#, offsets: [-81920, 328984, 769384, 1121959, 2383324, 2828970],
                  extraCodes: setup("pplbc8t"))
        try check(#"A $\hbox{\F cusp}$"#, offsets: [-81920, 1516530, 1927434, 2338338, 2662081],
                  extraCodes: setup("ptmbc8t"))
        let choice = String(repeating: #"{\hbox{\F cusp}}"#, count: 4)
        try check(#"A $\mathchoice\#(choice)$"#, offsets: [-81920, 1574194, 1956266, 2367170, 2690913],
                  extraCodes: setup("ptmrc8t"))
    }

    func testSmallCapsDoesNotCertifyInvisibleMaterialOrDifferentChoiceBranches() throws {
        let codes = #"\font\F=pplrc8t at 10pt \pdffontexpand\F 20 20 1 autoexpand\relax"#
        let group = #"{\hbox{\F cusp}}"#
        for text in [#"A $\hbox{\F c\kern0pt usp}$"#, #"A $\hbox{\F cusp\kern0pt}$"#,
                     #"A $\hbox{\kern1pt\F cusp}$"#, #"A $\hbox{\F cusp\kern1pt}$"#,
                     #"A $\hbox{\F \hbox{cusp}}$"#,
                     #"A $\mathchoice\#(group){\hbox{A}}\#(group)\#(group)$"#] {
            XCTAssertThrowsError(try check(text, offsets: [], extraCodes: codes)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testCenteredGraphicxSymbolKeepsTheAxisAndTheSelectedScriptSize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // Offsets from the following X. The DVI driver's paired scales
        // are applied around their recorded origin, without moving X.
        let cases: [(String, String, String, Int64, Int64, Int64)] = [
            (".7", #"$\scaledDot$ A."#, "cmsy10", 0, -848328, 458752),
            (".7", #"A $a_{\scaledDot h}$"#, "cmsy7", 2356033, -728111, 321126),
            (".5", #"A $a^{b_{\scaledDot}}$"#, "cmsy5", 2697443, -1000250, 163840),
            ("1.3", #"A $a_{\scaledDot h}$"#, "cmsy7", 2194922, -664077, 596378)
        ]
        for (factor, body, font, x, y, size) in cases {
            let source = #"""
            \documentclass{article}\usepackage{graphicx}\pagestyle{empty}
            \makeatletter
            \newcommand*\scaledDot{\mathpalette\scaleSymbol{\#(factor)}}
            \newcommand*\scaleSymbol[2]{\mathbin{\vcenter{\hbox{\scalebox{#2}{$\m@th#1\bullet$}}}}}
            \begin{document}
            \sffamily \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=44pt
            \spaceskip=3pt plus18pt minus 1pt \parfillskip=0pt \parindent=0pt
            \noindent \#(body)\par
            \pdfprotrudechars=0 \pdfadjustspacing=0 \noindent X\par
            \end{document}
            """#
            try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
            for profile in [BarenEngineProfile.dvi, .pdfTeX] {
                let doc = try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                    texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile).document
                let runs = try XCTUnwrap(doc.pages.first).runs
                let last = try XCTUnwrap(runs.last)
                let symbols = runs.filter { $0.texFont == font && $0.texSlot == 15 }
                XCTAssertEqual(symbols.count, 1)
                let dot = try XCTUnwrap(symbols.first)
                XCTAssertEqual(last.text, "X")
                XCTAssertEqual(dot.xSP - last.xSP, x)
                XCTAssertEqual(dot.ySP - last.ySP, y)
                XCTAssertEqual(dot.sizeSP, size)
            }
        }
    }

    func testScaleProofRequiresAMatchedPairAndOneFixedSymbolBetweenTheMarkers() throws {
        let point = SourcePoint(file: "scope.tex", line: 1, column: 1)
        let factor = try XCTUnwrap(GraphicsScale("0.7"))
        func marker(_ body: GraphicsTransformSpecial.Body) -> MathRule {
            let special = PGFSpecial(body: .pageTransform(.init(body: body, source: point)), source: point)
            return MathRule(xSP: 0, ySP: 0, widthSP: 0, heightSP: 0, pgf: special)
        }
        let dot = MathRun(text: "•", xSP: 0, ySP: 0, sizeSP: 458752, advanceSP: 268514,
                          texFont: "cmsy7", texSlot: 15)
        var box = MathBox(runs: [dot])
        box.addRule(marker(.beginScale(factor)), first: true)
        box.addRule(marker(.endScale(factor)))
        XCTAssertTrue(box.isScaledSymbol)
        var different = box
        different.rules[1] = marker(.endScale(try XCTUnwrap(GraphicsScale("0.8"))))
        XCTAssertFalse(different.isScaledSymbol)
        different = box
        different.paintOrder.swapAt(0, 1)
        XCTAssertFalse(different.isScaledSymbol)
        different = box
        different.runs[0].texFont = "cmr7"
        XCTAssertFalse(different.isScaledSymbol)
        different = box
        different.rules[0] = marker(.begin(.left))
        different.rules[1] = marker(.end)
        XCTAssertFalse(different.isScaledSymbol)
        var row = InlineMathEdges()
        let scaled = MathItem.packed(box, centeredOnAxis: true)
        XCTAssertFalse(row.append(.choice(Array(repeating: [.group([]), scaled], count: 4)), first: true))
        let turn = MathItem.packed(different, centeredOnAxis: true)
        XCTAssertFalse(row.append(.choice([[scaled], [turn], [scaled], [scaled]]), first: true))
        different = box
        different.addRule(marker(.beginScale(factor)), first: true)
        different.addRule(marker(.endScale(factor)))
        XCTAssertFalse(different.isScaledSymbol)
        box.runs.append(dot)
        XCTAssertFalse(box.isScaledSymbol)
    }

    func testEveryBranchMustCertifyASingleFixedGlyph() {
        func accepts(_ item: MathItem) -> Bool {
            var edge = InlineMathEdges()
            return edge.append(item, first: true)
        }
        let symbol = MathRun(text: "x", xSP: 0, ySP: 0, sizeSP: 655360, advanceSP: 340000, texFont: "cmmib10", texSlot: 120)
        var letter = symbol
        letter.texFont = "cmbx10"
        let box = MathBox(widthSP: 340000, runs: [symbol])
        let packed = MathItem.packed(box, centeredOnAxis: false)
        let text = MathItem.packed(MathBox(runs: [letter]), centeredOnAxis: false)
        XCTAssertTrue(accepts(.choice([[packed], [packed], [packed], [packed]])))
        let smashed: [MathItem] = [.group([]), packed]
        XCTAssertTrue(accepts(.choice(Array(repeating: smashed, count: 4))))
        XCTAssertFalse(accepts(.choice([smashed, smashed, smashed, [.group([]), text]])))
        XCTAssertFalse(accepts(.choice([smashed, smashed, smashed, [.group([packed]), packed]])))
        XCTAssertFalse(accepts(.choice([smashed, smashed, smashed, [packed, .group([])]])))
        XCTAssertFalse(accepts(.choice([[packed], [packed], [packed], [text]])))
        XCTAssertFalse(accepts(.choice([[packed], [packed], [packed], []])))
        XCTAssertFalse(accepts(.packed(box, centeredOnAxis: true)))
        XCTAssertFalse(accepts(.packed(MathBox(runs: [symbol, symbol]), centeredOnAxis: false)))
        XCTAssertFalse(accepts(text))
    }
}
