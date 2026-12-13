import XCTest
@testable import BarenCore

final class Dvips600MotionTests: XCTestCase {
    func testAdjacentScaledPointsChooseTheObservedPixel() throws {
        // The pinned 600 dpi driver trace starts one inch from the sheet.
        let samples: [(Int64, Int64)] = [(9_476_520, 600), (9_476_521, 601),
                                        (14_212_807, 1200), (14_212_808, 1201)]
        for (x, pixel) in samples {
            var motion = Dvips600Motion()
            motion.right(x - 4_736_287)
            motion.down(8_865_055 - 4_736_287)
            XCTAssertEqual(motion.deviceX, pixel)
            XCTAssertEqual(motion.deviceY, 523)
        }
    }

    func testNegativePositionsAndPreFontRelativeMotions() throws {
        // In the floating-conversion dvips build, PixRound uses floor even
        // for negative DVI positions. The first font has not been selected
        // yet when these paragraph-leading specials are emitted.
        var negative = Dvips600Motion()
        negative.right(-1_835_008)
        negative.down(-1_769_472)
        XCTAssertEqual(negative.deviceX, -232)
        XCTAssertEqual(negative.deviceY, -224)
        var leading = Dvips600Motion()
        leading.right(4_063_232)
        for _ in 0..<3 {
            leading.right(3932)
            XCTAssertEqual(leading.deviceX, 515)
        }
        var glyph = Dvips600Motion()
        glyph.selectFont(sizeSP: 655_360)
        glyph.right(4_063_232)
        glyph.advanceGlyph(widthSP: 509_726)
        for (delta, pixel) in [(Int64(-2425), Int64(580)), (-5243, 579), (-69_927, 570)] {
            glyph.right(delta)
            XCTAssertEqual(glyph.deviceX, pixel)
        }
    }

    func testBoundedGlyphDriftAndShortRelativeKerns() {
        var letters = Dvips600Motion(), gap = Dvips600Motion()
        letters.selectFont(sizeSP: 655_360)
        gap.selectFont(sizeSP: 655_360)
        for _ in 0..<20 { letters.advanceGlyph(widthSP: 3600) }
        gap.right(20 * 3600)
        XCTAssertEqual(letters.horizontal, gap.horizontal)
        XCTAssertEqual(gap.deviceX, 9)
        XCTAssertEqual(letters.deviceX, 3)
        letters.right(-3600)
        XCTAssertEqual(letters.deviceX, 3)
        letters.right(-700_000)
        gap.right(-703_600)
        XCTAssertEqual(letters.deviceX, gap.deviceX)
        XCTAssertEqual(letters.horizontal, gap.horizontal)
    }

    func testPopRestoresBothAxesButKeepsTheSelectedFont() {
        var motion = Dvips600Motion()
        motion.selectFont(sizeSP: 655_360)
        motion.right(24_567)
        motion.down(-45_678)
        let saved = motion
        motion.right(-300_001)
        motion.down(613_000)
        motion.selectFont(sizeSP: 786_432)
        motion.restorePosition(saved)
        XCTAssertEqual(motion.horizontal, saved.horizontal)
        XCTAssertEqual(motion.vertical, saved.vertical)
        XCTAssertEqual(motion.deviceX, saved.deviceX)
        XCTAssertEqual(motion.deviceY, saved.deviceY)
        XCTAssertEqual(motion.thinSpace, 131_072)
    }

    func testNamedPaperAndShortOrRoundTripPDFNumbers() throws {
        let paper = try DVIPaperEncoding(widthSP: 39_158_276, heightSP: 55_380_990)
        let named = try Dvips600PageGeometry(paper: paper, namedA4: true)
        XCTAssertEqual(named.paperWidthBP, 595.275696)
        XCTAssertEqual(named.paperHeightBP, 841.889893)
        XCTAssertNotEqual(try Dvips600PageGeometry(paper: paper).paperHeightBP, named.paperHeightBP)
        var motion = Dvips600Motion()
        motion.right(8_981_564 - 4_736_287)
        motion.down(8_865_055 - 4_736_287)
        let point = try motion.currentPoint(on: named)
        XCTAssertEqual(point.x, 538)
        XCTAssertEqual(point.y, 523.000122)
        var state = HyperrefPositionState()
        for operation in [HyperrefPositionCommand.start, .anchor(baseline: 12)] {
            _ = try state.apply(operation, currentPoint: point, paperHeightBP: named.paperHeightBP, page: 1)
        }
        XCTAssertEqual(DocumentView.decimal(try XCTUnwrap(state.horizontalView), roundTrip: true), 136.802094)
        XCTAssertEqual(DocumentView.decimal(try XCTUnwrap(state.verticalView), roundTrip: true), 716.894531)
        XCTAssertEqual(DocumentView.decimal(677.002, roundTrip: true), 677.002)
        XCTAssertEqual(DocumentView.normalizedNumber(136.802094), 136.802)
        XCTAssertEqual(DocumentView.dviDecimal(Float(-1e-8)), "-0.00000001")
    }
}
