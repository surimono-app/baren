import Foundation
import XCTest
@testable import BarenCore

final class MathMarginPackageTests: XCTestCase {
    // Compare with latex DVI positions relative to X on the next line.
    // Load the packages to exercise mathchoice, NFSS, scripts and
    // delimiter sizing through the actual macros.
    private func check(_ text: String, offsets: [Int64], extraCodes: String = "", slots: [UInt8]? = nil,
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
            if let slots {
                XCTAssertEqual(runs.prefix(slots.count).compactMap(\.texSlot), slots, text, file: file, line: line)
            }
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
                        #"\displaystyle\operatorname*{max}_2"#, #"\mathop{1}\limits^2"#] {
            XCTAssertThrowsError(try check("A $\(formula)$", offsets: [])) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testAutomaticLimitsUseTheCurrentStyleForMarginCharacters() throws {
        try check(#"A $\max_m$"#, offsets: [-81920, 1166063, 1712198, 2039879, 2385765])
        try check(#"A $\operatorname*{max}_2$"#, offsets: [-81920, 1539681, 2085816, 2413497, 2759383])
        try check(#"$\operatorname*{12}$ A."#, offsets: [-78643, 249038, 2383324, 2828970])
        try check(#"A $\operatorname*{12}^2_2$"#, offsets: [-81920, 1934219, 2261900, 2589581, 2589581])
    }

    func testLeadingLocalStyleSelectsTheFontInsideAScript() throws {
        try check(#"A $a^{\scriptscriptstyle(\theta)}$"#, offsets: [-81920, 1916164, 2262580, 2440075, 2673321])
        try check(#"A $1^{\scriptscriptstyle 2}$"#, offsets: [-81920, 2300127, 2627808])
        try check(#"A ${\scriptstyle 12}$"#, offsets: [-81920, 2530916, 2792151])
        try check(#"A $1^{\scriptscriptstyle\max_2}$"#, offsets: [-81920, 1450422, 1778103, 2137647, 2360655, 2595040])
    }

    func testOperatorEdgesRejectStackedPlacementAndNonzeroLeadingKern() {
        let symbol = MathItem.symbol(MathSymbol(code: 49, text: "1"))
        func accepts(_ items: [MathItem], _ placement: LimitPlacement) -> Bool {
            var row = InlineMathEdges()
            return row.append(.operatorNucleus(.group(items), placement), first: true)
        }
        XCTAssertTrue(accepts([.space(.fixed(0)), symbol], .side))
        XCTAssertFalse(accepts([.space(.fixed(0))], .side))
        XCTAssertFalse(accepts([.space(.fixed(1)), symbol], .side))
        XCTAssertFalse(accepts([symbol], .stacked))
        XCTAssertTrue(accepts([symbol], .automatic))
        var display = InlineMathEdges()
        XCTAssertFalse(display.append(.group([.style(.display), symbol]), first: true))
        XCTAssertFalse(display.append(.operatorNucleus(.group([symbol]), .automatic), first: true,
                                      context: .init(style: .display, fixedOperators: true)))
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

    func testVariableDelimiterEdgesUseTheOuterGlyphsAndRespectNullBoxes() throws {
        let codes = #"\lpcode\font40=315 \rpcode\font41=294 \lpcode\font91=345 \rpcode\font93=384"#
        try check(#"$\left(12\right)$ A."#, offsets: [-206439, 48424, 376105, 703786, 2383324, 2828970],
                  extraCodes: codes)
        try check(#"A $\left(12\right)$"#, offsets: [-81920, 1911172, 2166035, 2493716, 2821397], extraCodes: codes)
        try check(#"A $\left[12\right]$"#, offsets: [-81920, 2115791, 2297836, 2625517, 2953198], extraCodes: codes)
        try check(#"A $\left.12\right)$"#, offsets: [-81920, 2166035, 2493716, 2821397], extraCodes: codes)
        try check(#"$\left(12\right.$ A."#, offsets: [-206439, 48424, 376105, 2383324, 2828970], extraCodes: codes)
        try check(#"$\left(\frac{1}{2}\right)$ A."#, offsets: [0, 379018, 379018, 718896, 2383324, 2828970],
                  extraCodes: codes)
        try check(#"A $\left(1+2\right)$ B."#, offsets: [-81920, 1110182, 1365045, 1838358, 2493716, 2821397, 0, 445646],
                  extraCodes: codes)
        try check(#"$\mathrm F_j^{-1}\big(\Phi\left(z_{ij}/ c_j \big) \right)$ A."#,
                  offsets: [0, 427806, 837407, 427806, 1131410, 1431785, 2014325, 2314700, 2619475,
                            2804895, 3081035, 3408716, 3692327, 3968467, 4268842, -81920, 363726], extraCodes: codes)
    }

    func testVariableDelimiterEdgesUseTheFinalScopeAndScriptStyle() throws {
        let codes = #"\lpcode\font40=315 \rpcode\font41=294 \lpcode\smallroman40=261 \rpcode\smallroman41=341"#
        try check(#"$\scriptstyle\left(12\right)$ A."#, offsets: [-136364, 68437, 329672, 590907, 2383324, 2828970],
                  extraCodes: codes)
        try check(#"A $1_{\left(12\right)}$"#, offsets: [-81920, 1769225, 2096906, 2301707, 2562942, 2824177],
                  extraCodes: codes)
        try check(#"$\left\{1\right\}$ A."#, offsets: [0, 327681, 655362, 2383324, 2828970], extraCodes: codes)
        // The assignment in the inner group has ended before TeX builds
        // the list. The original null delimiter width is again 1.2pt.
        try check(#"$\left.\nulldelimiterspace=0pt 1\right)$ A."#, offsets: [78643, 406324, 2383324, 2828970],
                  extraCodes: codes)
        for text in [#"$\nulldelimiterspace=0pt\left.12\right)$ A."#,
                     #"$\left(1\right)\nulldelimiterspace=0pt$ A."#] {
            XCTAssertThrowsError(try check(text, offsets: [], extraCodes: codes)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testFenceEdgesRequireKnownCodesAndUnalteredFamilies() {
        func permits(_ parameters: MathParameters, left: Int = 0x028300) -> Bool {
            let breaks = InlineMathBreaks(parameters: parameters)
            breaks.appendNucleus(.delimited(MathDelimiterCode(left), [], MathDelimiterCode(0x029301)), style: .text)
            return breaks.marginEdges != nil
        }
        let stock = MathParameters.standard
        XCTAssertTrue(permits(stock))
        XCTAssertFalse(permits(stock, left: 0x141300))
        for index in [0, 2, 3] {
            var changed = stock
            changed.familyFaces[index] = "OML/cmm/m/it"
            XCTAssertFalse(permits(changed))
        }
        var assigned = stock
        assigned.localTextFontZero = FontInstance(name: "pplr8t", size: 655360)
        XCTAssertFalse(permits(assigned))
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
        breaks.noteSpace(.fixed(7))
        breaks.finish(MathBox(), penalty: 500)
        breaks.appendNucleus(symbol, style: .text)
        breaks.finish(MathBox(), penalty: 500)
        breaks.noteSpace(.fixed(7))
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

    func testPackedCourierKeepsOtherFormsAndBodyExpansionOutsideTheSupportedSet() throws {
        let setup = #"\font\F=pcrr8t at 10pt \pdffontexpand\F 20 20 1 autoexpand\relax"#
        for (input, codes) in [(#"A $\mbox{\F C1}$"#, setup),
                               (#"A $\mbox{\F CL}$"#, #"\font\F=pcrro8t at 10pt"#)] {
            XCTAssertThrowsError(try check(input, offsets: [], extraCodes: codes)) { error in
                XCTAssertTrue(String(describing: error).contains("Font expansion requires ordinary text"), "\(error)")
            }
        }
        XCTAssertThrowsError(try check(#"A {\F CL}"#, offsets: [], extraCodes: setup)) { error in
            XCTAssertTrue(String(describing: error).contains("Unsupported expanded font pcrr8t"), "\(error)")
        }
    }

    func testPackedCourierSubscriptMarginsAndPosition() throws {
        for face in ["pcrr8t", "pcrb8t"] {
            let codes = #"\font\F=\#(face) at 10pt \lpcode\F67=125 \rpcode\F76=200"#
            try check(#"$\mbox{\F CL}$ A."#, offsets: [-81920, 311296, 2383324, 2828970], extraCodes: codes)
            try check(#"A $\rho_{\mbox{\F CL}}$"#, offsets: [-81920, 1856625, 2195456, 2588672],
                      extraCodes: codes)
            try check(#"A $\rho_{\mbox{\F CL}}=0.5$"#,
                      offsets: [-81920, 955337, 1294168, 1687384, 2373858, 0, 327681, 509726],
                      extraCodes: codes)
        }
    }

    func testPackedDashesUseTheirActualLigatureAndMarginSlots() throws {
        let codes = #"\font\F=pplrc8t at 10pt \lpcode\F97=125 \rpcode\F98=200 \lpcode\F45=125 \rpcode\F45=200"#
        try check(#"$\mbox{\F a--b}$ A."#, offsets: [-81920, 358480, 718928, 2383324, 2828970],
                  extraCodes: codes, slots: [97, 21, 98])
        try check(#"$\mbox{\F -ab}$ A."#, offsets: [-81920, 169080, 609480, 2383324, 2828970],
                  extraCodes: codes, slots: [45, 97, 98])
        try check(#"A $\mbox{\F ab-}$"#, offsets: [-81920, 1970681, 2411081, 2763656], extraCodes: codes)
    }

    func testHyphenatedSmallCapsLabelInAFormulaKeepsItsPackedAdvance() throws {
        let codes = #"\font\F=pplrc8t at 10pt \lpcode\F98=125 \rpcode\F110=200"#
        try check(#"$\mbox{\F burn-in}$ A."#,
                  offsets: [-81920, 270655, 711055, 1093783, 1561703, 1812703, 2021759, 2620751, 3048921],
                  extraCodes: codes)
        try check(#"A $\mbox{\F burn-in}$"#,
                  offsets: [-81920, 477257, 829832, 1270232, 1652960, 2120880, 2371880, 2580936],
                  extraCodes: codes)
        try check(#"A $T_{\mbox{\F burn-in}}=0.5$"#,
                  offsets: [-81920, 477257, 860233, 1212808, 1653208, 2035936, 2503856, 2754856, 2963912,
                            3646640, 0, 327681, 509726], extraCodes: codes)
    }

    func testPackedRomanDigitsUseTheActualTextSizeAndMarginCodes() throws {
        let setup = #"\def\F{\usefont{U}{missing}{m}{n}}"#
        try check(#"$\text{\F 1}$ A."#, offsets: [-78643, 2383324, 2828970], extraCodes: setup)
        try check(#"A $\text{\F 2}$"#, offsets: [-81920, 2700082], extraCodes: setup)
        try check(#"$\text{\F 5}_{h}$ A."#, offsets: [-157287, 170394, 2383324, 2828970], extraCodes: setup)
        try check(#"A $Z_{\text{\F 2}}$"#, offsets: [-81920, 2312008, 2759383], extraCodes: setup)
        try check(#"$\mbox{\F 1}$ A."#, offsets: [-78643, 2383324, 2828970], extraCodes: setup)
        for body in [#"$\text{\F 12}$ A."#, #"$\text{\F 1\kern0pt}$ A."#, #"$\hbox{\hbox{\F 1}}$ A."#] {
            XCTAssertThrowsError(try check(body, offsets: [], extraCodes: setup)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
        let expanded = setup + #"\pdffontexpand\font 20 20 1 autoexpand\relax"#
        XCTAssertThrowsError(try check(#"$\text{\F 1}$ A."#, offsets: [], extraCodes: expanded)) {
            XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
        }
    }

    func testLateExpansionCannotChangeTheMarginOfAPackedDigit() throws {
        let setup = #"\font\X=cmr10 \def\F{\usefont{U}{missing}{m}{n}}"#
        let late = #"\pdffontexpand\X 20 20 1 autoexpand\relax\font\Y=cmr10 \lpcode\Y49=500 \rpcode\Y50=550 "#
        for body in [#"$\text{\F 1}$ A."#, #"A $\text{\F 2}$"#] {
            for mode in ["", #"\pdfadjustspacing=0"#] {
                XCTAssertThrowsError(try check(body + late + mode, offsets: [], extraCodes: setup)) {
                    let reason = String(describing: $0)
                    XCTAssertTrue(reason.contains("Font expansion of math symbols") ||
                                  reason.contains(RomanParagraphMargins.unsupportedMaterial.description), reason)
                }
            }
        }
    }

    func testPackedUprightWordInsideInlineMathDoesNotExpandWithTheLine() throws {
        func setup(_ face: String, first: Int = 97, last: Int = 120) -> String {
            #"\font\F=\#(face) at 10pt \lpcode\F\#(first)=125 \rpcode\F\#(last)=200 \pdffontexpand\F 20 20 1 autoexpand\relax"#
        }
        let palatino = setup("pplr8t")
        try check(#"$\mbox{\F argmax}$ A."#, offsets: [-81920, 245760, 492831, 857207, 1435887, 1763567, 2383324, 2828970],
                  extraCodes: palatino)
        try check(#"A $\mbox{\F argmax}$"#, offsets: [-81920, 831009, 1158689, 1405760, 1770136, 2348816, 2676496],
                  extraCodes: palatino)
        try check(#"A $z=\mbox{\F argmax}_{R\in K}$"#,
                  offsets: [-81920, 1643163, 2373858, -81920, 245760, 492831, 857207, 1435887, 1763567,
                            2101727, 2498881, 2852048], extraCodes: palatino)
        try check(#"$\mbox{\F argmax}$ A."#, offsets: [-81920, 245760, 500688, 865064, 1447672, 1775352, 2383324, 2828970],
                  extraCodes: setup("pplb8t"))
        try check(#"$\mbox{\F argmax}$ A."#, offsets: [-81920, 209056, 415496, 743176, 1253039, 1544015, 2383324, 2828970],
                  extraCodes: setup("ptmr8t"))
        try check(#"A $\mbox{\F AVa}$"#, offsets: [-81920, 1895953, 2274097, 2686976],
                  extraCodes: setup("ptmb8t", first: 65, last: 97))
        for body in [#"arg\kern0pt max"#, #"arg max"#, #"\hbox{argmax}"#, #"argmax\kern1pt"#] {
            XCTAssertThrowsError(try check(#"A $\mbox{\F \#(body)}$"#, offsets: [], extraCodes: palatino)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testPackedUprightEdgesUseTheLigatureSlotAndTheSelectedFace() throws {
        let codes = #"\font\F=pplr8t at 10pt \lpcode\F28=260 \rpcode\F28=311 \lpcode\F30=240 \pdffontexpand\F 20 20 1 autoexpand\relax"#
        try check(#"$\mbox{\F fix}$ A."#, offsets: [-170394, 226094, 2383324, 2828970], extraCodes: codes)
        try check(#"A $\mbox{\F fi}$"#, offsets: [-81920, 2690913], extraCodes: codes)
        try check(#"$\mbox{\F ffi}$ A."#, offsets: [-157286, 2383324, 2828970], extraCodes: codes)
        let groups = String(repeating: #"{\mbox{\F argmax}}"#, count: 4)
        for (face, offsets) in [
            ("ptmr8t", [Int64(-81920), 1061041, 1352017, 1558457, 1886137, 2396000, 2686976]),
            ("pplb8t", [Int64(-81920), 829704, 1157384, 1412312, 1776688, 2359296, 2686976])
        ] {
            let word = #"\font\F=\#(face) at 10pt \rpcode\F120=200 \pdffontexpand\F 20 20 1 autoexpand\relax"#
            try check(#"A $\mbox{\F argmax}$"#, offsets: offsets, extraCodes: word)
            try check(#"A $\mathchoice\#(groups)$"#, offsets: offsets, extraCodes: word)
        }
        XCTAssertThrowsError(try check(#"A $\mbox{\F arg\G max}$"#, offsets: [],
                                       extraCodes: codes + #" \font\G=pplb8t at 10pt"#)) {
            XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
        }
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
        let cases: [(String, String, String, Int64, Int64, Int64, Int)] = [
            (".7", #"$\scaledDot$ A."#, "cmsy10", 0, -848328, 458752, 44),
            (".7", #"A $a_{\scaledDot h}$"#, "cmsy7", 2356033, -728111, 321126, 44),
            (".5", #"A $a^{b_{\scaledDot}}$"#, "cmsy5", 2697443, -1000250, 163840, 44),
            ("1.3", #"A $a_{\scaledDot h}$"#, "cmsy7", 2194922, -664077, 596378, 44),
            (".7", #"A $\begin{cases} a_{\scaledDot} \\ b\end{cases}$"#, "cmsy7", 5861012, -1728493, 321126, 104),
            (".7", #"A $\left\{\begin{array}{l} a_{\scaledDot h} \\ b\end{array}\right.$"#,
             "cmsy7", 5881870, -1484698, 321126, 104)
        ]
        for (factor, body, font, x, y, size, width) in cases {
            let source = #"""
            \documentclass{article}\usepackage{amsmath,graphicx}\pagestyle{empty}
            \makeatletter
            \newcommand*\scaledDot{\mathpalette\scaleSymbol{\#(factor)}}
            \newcommand*\scaleSymbol[2]{\mathbin{\vcenter{\hbox{\scalebox{#2}{$\m@th#1\bullet$}}}}}
            \begin{document}
            \sffamily \lpcode\font65=125 \rpcode\font46=200
            \pdffontexpand\font 20 20 1 autoexpand\relax
            \pdfprotrudechars=2 \pdfadjustspacing=2 \pretolerance=-1 \hsize=\#(width)pt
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

    func testAlignmentDoesNotCertifyAnArbitraryScaledGroup() throws {
        let source = #"""
        \documentclass{article}\usepackage{amsmath,graphicx}\pagestyle{empty}
        \begin{document}
        \sffamily\lpcode\font65=125 \pdffontexpand\font 20 20 1 autoexpand\relax
        \pdfprotrudechars=2 \pdfadjustspacing=2
        \noindent A $\begin{cases}a_{\vcenter{\hbox{\scalebox{.7}{$xy$}}}}\\b\end{cases}$\par
        \end{document}
        """#
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(source.utf8).write(to: root.appendingPathComponent("main.tex"))
        for profile in [BarenEngineProfile.dvi, .pdfTeX] {
            XCTAssertThrowsError(try Baren.compileProject(entry: "main.tex", root: root, maxPasses: 1,
                texmf: ReferenceTeX.current.distribution(), fontProfile: .computerModern, engineProfile: profile)) {
                XCTAssertTrue(String(describing: $0).contains("Font expansion requires ordinary text"), "\($0)")
            }
        }
    }

    func testScaleProofRemainsPrivateToLayout() throws {
        var rule = PageRule(xSP: 0, ySP: 0, widthSP: 0, heightSP: 0)
        rule.centeredScaleMarker = true
        let data = try JSONEncoder().encode(rule)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["centeredScaleMarker"])
        XCTAssertFalse(try JSONDecoder().decode(PageRule.self, from: data).centeredScaleMarker)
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
