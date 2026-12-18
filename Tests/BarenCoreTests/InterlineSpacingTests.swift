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
        XCTAssertEqual(spacing.distance(previousDepth: 6, height: 8, override: ignored + 1), 65_536_018)
    }

    func testFontLeadingAndSavedRegisterWidthAreIndependent() {
        let baseline = TeXGlue(widthSP: 99, stretch: .init(amountSP: 7, order: 2))
        let lineSkip = TeXGlue(widthSP: 6, shrink: .init(amountSP: 4, order: 1))
        let registers = ["baselineskip": baseline, "lineskip": lineSkip]
        var spacing = InterlineSpacing(leading: 13, lineSkip: 4, limit: 2)
        XCTAssertEqual(spacing.gap(previousDepth: 3, height: 8).register, "baselineskip")
        XCTAssertEqual(spacing.nativeGlue(previousDepth: 3, height: 8, registers: registers),
                       TeXGlue(widthSP: 2, stretch: baseline.stretch))
        XCTAssertEqual(spacing.afterHereFloat(registers: registers), baseline)
        XCTAssertEqual(spacing.gap(previousDepth: 4, height: 8).register, "lineskip")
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
