import XCTest
@testable import BarenCore

final class InterlineSpacingTests: XCTestCase {
    func testDepthOverrideSelectsTheGlueWithoutMovingThePrecedingBox() {
        let spacing = InterlineSpacing(leading: 13, lineSkip: 4, limit: 2)
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8), 18)
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: 3), 16)
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: 4), 18)
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: -2), 21)
        let ignored = InterlineGap.ignoredDepth
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: ignored), 14)
        XCTAssertNil(spacing.gap(previousDepth: ignored, height: 8))
        XCTAssertEqual(spacing.distance(previousDepth: ignored, height: 8), ignored + 8)
        XCTAssertEqual(spacing.distance(previousDepth: ignored, height: 8, override: 0), ignored + 13)
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: ignored + 1), 65_536_018)
    }

    func testNegativeBoxDepthSuppressesInterlineGlueBeforeABoxOrParagraph() throws {
        let cases: [(String, String, Int64)] = [
            ("", #"\hbox{B\vrule width1pt height8pt depth1pt}"#, 8 * 65_536),
            ("", #"\noindent B\par"#, 447_828),
            (#"\prevdepth=0pt\relax"#, #"\hbox{B\vrule width1pt height8pt depth1pt}"#, 13 * 65_536)
        ]
        for (override, next, distance) in cases {
            let source = #"""
            \documentclass{baren}\pagestyle{empty}\textheight=350pt\parskip=0pt
            \begin{document}
            \baselineskip=13pt plus3pt minus1pt\lineskip=4pt\lineskiplimit=0pt
            \setbox9=\hbox{A\vrule width1pt height8pt depth3pt}
            \dp9=-1000pt\relax \box9\kern1000pt\relax \#(override)\#(next)
            \penalty0\relax
            \typeout{SHRINK=\number\pageshrink}
            \end{document}
            """#
            let doc = try Baren.compile(entry: "main.tex", files: ["main.tex": source],
                                        fontProfile: .computerModern)
            // The kern cancels the box depth. An explicit zero overrides
            // the sentinel and restores the normal 13pt baseline distance.
            XCTAssertEqual(doc.pages.count, 1)
            XCTAssertEqual(doc.messages, [override.isEmpty ? "SHRINK=0" : "SHRINK=65536"])
            let runs = doc.pages.flatMap(\.runs)
            let first = try XCTUnwrap(runs.first { $0.text == "A" })
            let second = try XCTUnwrap(runs.first { $0.text == "B" })
            XCTAssertEqual(second.ySP - first.ySP, distance)
        }
    }

    func testFontLeadingAndSavedRegisterWidthAreIndependent() {
        let baseline = TeXGlue(widthSP: 99, stretch: .init(amountSP: 7, order: 2))
        let lineSkip = TeXGlue(widthSP: 6, shrink: .init(amountSP: 4, order: 1))
        let registers = ["baselineskip": baseline, "lineskip": lineSkip]
        var spacing = InterlineSpacing(leading: 13, lineSkip: 4, limit: 2)
        XCTAssertEqual(spacing.gap(previousDepth: 3, height: 8)?.register, "baselineskip")
        XCTAssertEqual(spacing.nativeGlue(previousDepth: 3, height: 8, registers: registers),
                       TeXGlue(widthSP: 2, stretch: baseline.stretch))
        XCTAssertEqual(spacing.afterHereFloat(registers: registers), baseline)
        XCTAssertEqual(spacing.gap(previousDepth: 4, height: 8)?.register, "lineskip")
        XCTAssertEqual(spacing.nativeGlue(previousDepth: 4, height: 8, registers: registers), lineSkip)
        XCTAssertEqual(spacing.nativeGlue(previousDepth: 4, height: 8, registers: [:]), TeXGlue(widthSP: 4))
        XCTAssertEqual(spacing.nativeGlue(previousDepth: 3, height: 8, registers: [:]), TeXGlue(widthSP: 2))
        let ignored = InterlineGap.ignoredDepth
        XCTAssertNil(spacing.nativeGlue(previousDepth: ignored, height: 8, registers: registers))
        XCTAssertEqual(spacing.nativeGlue(previousDepth: ignored + 1, height: 8, registers: [:]),
                       TeXGlue(widthSP: 65_536_004))
        spacing.limit = 14
        XCTAssertEqual(spacing.afterHereFloat(registers: registers), lineSkip)
        XCTAssertEqual(spacing.afterHereFloat(registers: [:]), TeXGlue(widthSP: 4))
    }
}
