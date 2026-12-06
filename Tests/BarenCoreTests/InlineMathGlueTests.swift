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
