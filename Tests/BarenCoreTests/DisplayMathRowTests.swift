import BarenParagraph
import XCTest
@testable import BarenCore

final class DisplayMathRowTests: XCTestCase {
    private func box(_ text: String, width: Int64, height: Int64 = 10) -> MathBox {
        let run = MathRun(text: text, xSP: 0, ySP: 0, sizeSP: 12, advanceSP: width)
        return MathBox(widthSP: width, ascentSP: height, descentSP: 2, runs: [run])
    }

    private func row(_ formula: MathBox, measure: Int64, left: Bool = false,
                     tagWidth: Int64 = 5) throws -> DisplayMathRow {
        let number = DisplayMathRow.Number(box: box("N", width: tagWidth, height: 14), left: left, symbolQuad: 7)
        return try DisplayMathRow(formula: formula, measure: measure, number: number,
                                  usesDisplaySkips: true)
    }

    func testEquationQuadUsesCompactParametersAndFailsForAnUnknownPhysicalFamily() throws {
        let metrics = try EngineJob.fixedFontMetrics.get()
        let compact = MathLayout(baseSize: 524_288, metrics: metrics, parameters: MathParameters())
        XCTAssertEqual(try compact.equationNumberQuad(), 524_289)
        let stock = MathLayout(baseSize: 524_288, metrics: metrics,
                               parameters: MathParameters(usesComputerModern: true))
        XCTAssertEqual(try stock.equationNumberQuad(), 557_064)
        let unknown = MathParameters(usesComputerModern: true, familyFaces: [2: "OMS/missing/m/n"])
        let missing = MathLayout(baseSize: 524_288, metrics: metrics, parameters: unknown)
        XCTAssertThrowsError(try missing.equationNumberQuad()) {
            XCTAssertTrue(String(describing: $0).contains("OMS/missing/m/n"))
        }
    }

    func testOddSpaceRoundsUpOnlyForASpacedDisplay() throws {
        let formula = box("X", width: 20)
        for spaced in [true, false] {
            let display = try DisplayMathRow(formula: formula, measure: 31, number: nil,
                                             usesDisplaySkips: spaced)
            XCTAssertEqual(display.shift, spaced ? 6 : 5)
            XCTAssertEqual(display.formulaOffset, display.shift)
            XCTAssertEqual(display.box, formula)
        }
    }

    func testNumberedRowRetainsItsShiftSeparatelyFromItsWidth() throws {
        var formula = box("X", width: 16)
        let right = try row(formula, measure: 32)
        XCTAssertEqual(right.box.runs.map(\.text), ["X", "N"])
        XCTAssertEqual(right.box.runs.map(\.xSP), [0, 21])
        XCTAssertEqual(right.box.widthSP, 26)
        XCTAssertEqual(right.shift, 6)
        XCTAssertEqual(right.formulaOffset, 6)
        let left = try row(formula, measure: 32, left: true)
        XCTAssertEqual(left.box.runs.map(\.text), ["N", "X"])
        XCTAssertEqual(left.box.runs.map(\.xSP), [0, 10])
        XCTAssertEqual(left.box.widthSP, 26)
        XCTAssertEqual(left.shift, 0)
        XCTAssertEqual(left.formulaOffset, 10)

        formula.startsWithGlue = true
        XCTAssertEqual(try row(formula, measure: 32).formulaOffset, 0)
        XCTAssertEqual(try row(formula, measure: 32, left: true).formulaOffset, 16)
        // At twice the tag width even a leading glue keeps the centered offset.
        XCTAssertEqual(try row(formula, measure: 36).formulaOffset, 10)
    }

    func testOneSpBeyondFiniteShrinkSeparatesTheNumberWithoutShrinkingTheBody() throws {
        var formula = box("X", width: 16)
        formula.appendMathSpace(TeXGlue(widthSP: 4, shrink: .init(amountSP: 3)), collect: true)
        let fits = try row(formula, measure: 29)
        XCTAssertNil(fits.trailingNumber)
        XCTAssertEqual(fits.box.runs.map(\.text), ["X", "N"])
        XCTAssertEqual(fits.box.runs.map(\.xSP), [0, 20])
        XCTAssertEqual(fits.box.widthSP, 25)
        XCTAssertEqual(fits.shift, 4)
        XCTAssertFalse(fits.residualOverfull)
        let separate = try row(formula, measure: 28)
        XCTAssertEqual(separate.box, formula)
        XCTAssertEqual(separate.trailingNumber?.widthSP, 5)
        XCTAssertEqual(separate.firstHeight, 10)
        let leading = try row(formula, measure: 28, left: true)
        XCTAssertEqual(leading.leadingNumber?.widthSP, 5)
        XCTAssertNil(leading.trailingNumber)
        XCTAssertEqual(leading.firstHeight, 14)
        let overfull = try row(formula, measure: 16)
        XCTAssertTrue(overfull.residualOverfull)
        XCTAssertEqual(overfull.box.widthSP, 16)
        XCTAssertTrue(overfull.box.inlineGlues.isEmpty)
    }

    func testInfiniteShrinkUsesSignedTotalsPerOrder() throws {
        var formula = box("X", width: 20)
        formula.appendMathSpace(TeXGlue(shrink: .init(amountSP: 2, order: 2)), collect: true)
        XCTAssertNil(try row(formula, measure: 28).trailingNumber)
        formula.appendMathSpace(TeXGlue(shrink: .init(amountSP: -2, order: 2)), collect: true)
        XCTAssertNotNil(try row(formula, measure: 28).trailingNumber)
        formula.appendMathSpace(TeXGlue(shrink: .init(amountSP: -1, order: 1)), collect: true)
        let signed = try row(formula, measure: 28)
        XCTAssertNil(signed.trailingNumber)
        XCTAssertEqual(signed.shift, 4)
        XCTAssertEqual(signed.box.runs.map(\.xSP), [0, 19])
        XCTAssertEqual(signed.box.widthSP, 24)
        XCTAssertFalse(signed.residualOverfull)
    }

    func testCompactNumberedRowKeepsTheLowerHalfOfOddAvailableSpace() throws {
        let number = DisplayMathRow.Number(box: box("N", width: 5), left: false, symbolQuad: 7)
        let compact = try DisplayMathRow(formula: box("X", width: 20), measure: 41, number: number,
                                         usesDisplaySkips: false)
        XCTAssertEqual(compact.shift, 10)
        XCTAssertEqual(compact.box.widthSP, 31)
        XCTAssertEqual(try row(box("X", width: 20), measure: 41).shift, 11)
    }

    func testZeroWidthStillRequestsItsOwnLine() throws {
        let formula = box("X", width: 20)
        let display = try row(formula, measure: 120, tagWidth: 0)
        XCTAssertEqual(display.trailingNumber?.widthSP, 0)
        XCTAssertEqual(display.box, formula)
        XCTAssertEqual(display.shift, 50)
    }
}
