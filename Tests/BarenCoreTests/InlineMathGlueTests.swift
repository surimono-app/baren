import BarenParagraph
import XCTest
@testable import BarenCore

final class InlineMathGlueTests: XCTestCase {
    // The expected offsets are from 10 pt Computer Modern in the e-upTeX
    // independent upTeX article specimens. The trailing Z
    // also measures the enclosing box, including the last italic correction.
    private func page(_ body: String) throws -> BarenPage {
        let source = #"\documentclass{baren}\begin{document}\noindent "# + body + #"\par\end{document}"#
        let document = try Baren.compile(entry: "main.tex", files: ["main.tex": source], fontProfile: .computerModern)
        return try XCTUnwrap(document.pages.first)
    }

    private func offsets(_ page: BarenPage) throws -> [Int64] {
        let start = try XCTUnwrap(page.runs.first).xSP
        return page.runs.map { $0.xSP - start }
    }

    private func ink(_ text: String) -> MathBox {
        let run = MathRun(text: text, xSP: 0, ySP: 0, sizeSP: 10, advanceSP: 4)
        var ink = MathBox(widthSP: 4, ascentSP: 8, descentSP: 2, runs: [run])
        ink.addRule(MathRule(xSP: 1, ySP: -3, widthSP: 2, heightSP: 1))
        return ink
    }

    func testPackingSharesRoundingAcrossTextAndRulesAndLeavesTheOriginalIntact() throws {
        let gap = TeXGlue(widthSP: 2, stretch: .init(amountSP: 1), shrink: .init(amountSP: 1))
        var box = ink("A")
        for letter in ["B", "C"] {
            box.appendMathSpace(gap, collect: true)
            box.place(ink(letter), x: box.widthSP, y: 0)
        }
        var total = LineElasticity()
        total.add(gap)
        box.addElasticity(to: &total)
        var stretch = LineGlueAdjustment(shortfallSP: 2, elasticity: total)
        // The preceding text used the first rounded sp. After the next
        // gap the cumulative change is still 1sp. Only C moves.
        XCTAssertEqual(try stretch.width(of: gap), 3)
        let packed = try box.packingGlues(using: &stretch)
        XCTAssertEqual(packed.widthSP, 17)
        XCTAssertEqual(packed.runs.map(\.xSP), [0, 6, 13])
        XCTAssertEqual(packed.rules.map(\.xSP), [1, 7, 14])
        XCTAssertEqual(packed.paintOrder, box.paintOrder)
        XCTAssertTrue(packed.inlineGlues.isEmpty)
        XCTAssertEqual(try packed.packingGlues(using: &stretch), packed)

        var fractional = LineGlueAdjustment(shortfallSP: -2, elasticity: total)
        XCTAssertEqual(try fractional.width(of: gap), 1)
        let rounded = try box.packingGlues(using: &fractional)
        XCTAssertEqual(rounded.widthSP, 15)
        XCTAssertEqual(rounded.runs.map(\.xSP), [0, 6, 11])
        XCTAssertEqual(rounded.rules.map(\.xSP), [1, 7, 12])

        var shrink = LineGlueAdjustment(shortfallSP: -6, elasticity: total)
        XCTAssertEqual(try shrink.width(of: gap), 1)
        let smaller = try box.packingGlues(using: &shrink)
        XCTAssertEqual(smaller.widthSP, 14)
        XCTAssertEqual(smaller.runs.map(\.xSP), [0, 5, 10])
        XCTAssertEqual(smaller.rules.map(\.xSP), [1, 6, 11])
        XCTAssertEqual(box.widthSP, 16)
        XCTAssertEqual(box.runs.map(\.xSP), [0, 6, 12])
        XCTAssertEqual(box.inlineGlues.count, 2)
    }

    func testTrailingGlueResizesOnlyTheFormulaInsideAFragment() throws {
        var box = ink("A")
        box.appendMathSpace(TeXGlue(widthSP: 2, stretch: .init(amountSP: 1)), collect: true)
        let original = InlineFormula(box, surround: 2, closingSurround: 3, discardableTail: true)
        var fragment = Fragment(formula: original, text: "", source: SourcePoint(file: "line.tex", line: 1, column: 1),
                                link: nil, size: 10, width: 11)
        var total = LineElasticity()
        fragment.addElasticity(to: &total)
        var adjustment = LineGlueAdjustment(shortfallSP: 3, elasticity: total)
        try fragment.packInlineMath(using: &adjustment)
        let packed = try XCTUnwrap(fragment.formula)
        XCTAssertEqual(packed.box.widthSP, 9)
        XCTAssertEqual(packed.box.runs, box.runs)
        XCTAssertEqual(packed.box.rules, box.rules)
        XCTAssertEqual(fragment.width, 14)
        XCTAssertEqual(packed.surround, 2)
        XCTAssertEqual(packed.closingSurround, 3)
        XCTAssertTrue(packed.discardableTail)
        XCTAssertEqual(original.box.widthSP, 6)
    }

    func testStandaloneMathReturnsNaturalGeometryAndRejectsAnInvalidGlueOrder() throws {
        let metrics = try EngineJob.fixedFontMetrics.get()
        let natural = try DisplayMath.typeset(#"A\mskip0mu plus 1fill B"#, sizeSP: 655360, metrics: metrics, presentation: .inline)
        let rigid = try DisplayMath.typeset(#"A\mkern0mu B"#, sizeSP: 655360, metrics: metrics, presentation: .inline)
        XCTAssertEqual(natural, rigid)
        XCTAssertThrowsError(try DisplayMath.typeset(#"A\mskip0mu plus 1fillll B"#, sizeSP: 655360, metrics: metrics))
    }

    func testRepeatedShortSpacingCommandsStayWithinTheFormulaInputLimit() throws {
        let spaces = String(repeating: #"\:"#, count: 160)
        let dense = try page(#"\hbox{$A"# + spaces + #"B$}Z"#)
        let explicit = try page(#"\hbox{$A\mskip640mu B$}Z"#)
        XCTAssertEqual(try offsets(dense), try offsets(explicit))
    }

    func testEquationNumberAndBodyKeepIndependentScannedGlue() throws {
        let scanned = try page(#"$$A\mskip1mu B\eqno C\mskip9mu D$$"#)
        let rigid = try page(#"$$A\mkern1mu B\eqno C\mkern9mu D$$"#)
        XCTAssertEqual(scanned.runs.map(\.texSlot), rigid.runs.map(\.texSlot))
        XCTAssertEqual(try offsets(scanned), try offsets(rigid))
    }

    func testLocalHSizePositionsDisplayAndItsTag() throws {
        let narrower = try page(#"\hsize=200pt $$A+B\eqno C$$"#)
        let wider = try page(#"\hsize=300pt $$A+B\eqno C$$"#)
        XCTAssertEqual(wider.runs[0].xSP - narrower.runs[0].xSP, 50 * 65536)
        XCTAssertEqual(try XCTUnwrap(wider.runs.last).xSP - XCTUnwrap(narrower.runs.last).xSP, 100 * 65536)
    }

    func testFiniteMediumGlueRoundsCumulativelyOnStretchAndShrink() throws {
        let stretched = try page(#"\hbox spread 7sp{$A+B+C$}Z"#)
        let shrunk = try page(#"\hbox spread -5sp{$A+B+C$}Z"#)
        XCTAssertEqual(try offsets(stretched), [0, 637155, 1292515, 1968125, 2623485, 3138761])
        XCTAssertEqual(try offsets(shrunk), [0, 637152, 1292508, 1968116, 2623473, 3138749])
    }

    func testMathAndTextUseOneAccumulatorAndRespectHigherOrders() throws {
        let shared = try page(#"\hbox spread 11sp{X\hskip0pt plus 1pt$A+B$\hskip0pt plus 1pt C}Z"#)
        XCTAssertEqual(try offsets(shared), [0, 491524, 1128680, 1784040, 2314020, 2787336])
        let viaFill = try page(#"\medmuskip=4mu plus 1fil\hbox spread 11pt{X\hskip0pt plus 1fil$A+B\mskip0mu plus 1fill C$Y}Z"#)
        XCTAssertEqual(try offsets(viaFill), [0, 491521, 1128674, 1784032, 3034905, 3550181, 4041702])
    }

    func testPackedSubformulaIsSealedAndFollowingRuleMovesWithItsNucleus() throws {
        let nested = try page(#"\hbox spread 1pt{\hbox spread 3sp{$A+B$}$C+D$}Z"#)
        XCTAssertEqual(try offsets(nested), [0, 637154, 1292514, 1822491, 2516167, 3204293, 3765081])
        let ruled = try page(#"\hbox spread 1pt{$A+\overline{B}+C$}Z"#)
        XCTAssertEqual(try offsets(ruled), [0, 653537, 1325279, 2017272, 2689014, 3204290])
        let rule = try XCTUnwrap(ruled.rules.first)
        XCTAssertEqual(rule.xSP, ruled.runs[2].xSP)
        XCTAssertEqual(rule.widthSP, 529977)
    }

    func testExplicitGlueAndLateAutomaticSpacingUseTheirOwnRegisterValues() throws {
        let late = try page(#"\hbox spread 11sp{$A\mskip\medmuskip B+C\medmuskip=1mu plus 1fill$}Z"#)
        let manual = try page(#"\medmuskip=1mu plus 1fill\hbox spread 11sp{$A\mskip4mu plus 2mu minus 4mu B+C$}Z"#)
        XCTAssertEqual(try offsets(late), try offsets(manual))
    }
}
