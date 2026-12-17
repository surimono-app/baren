import XCTest
@testable import BarenCore

final class StockCMRAVPackingTests: XCTestCase {
    private typealias Packing = StockCMRAVPackingReference

    func testBundledAVPairMatchesExplicitKernNaturalWidth() throws {
        let face = try StockTextFace.select(.regular, at: 655_360)
        XCTAssertEqual(face.name, "cmr10")
        let pair = try face.shape("AV", at: 655_360)
        XCTAssertEqual(pair.glyphs.map(\.slot), [65, 86])
        XCTAssertEqual(pair.glyphs.map(\.width), [491_521, 491_521])
        XCTAssertEqual(pair.glyphs.map(\.kernAfter), [-72_819, 0])
        XCTAssertEqual(pair.width, 910_223)
        let a = try face.shape("A", at: 655_360)
        let v = try face.shape("V", at: 655_360)
        XCTAssertEqual(a.width - 72_819 + v.width, pair.width)
    }

    // Original plain pdfTeX 1.40.29, cmr10 at 10pt (TFM SHA-256
    // 87f2d8981927644cbecaf3d639e96e348ea4e7be49d8804468bd8ba9ff3f5244),
    // autoexpand 40 40 10, parindent=0pt, tolerance=10000,
    // pdfadjustspacing=2, protrusion off, efcode A=1000/V=500/Z=0.
    // W = AV or A\kern-72819sp V. Set hsize = 2017054sp + delta, then
    // \noindent W\nobreak\hskip3pt plus 20000sp minus 20000sp W\penalty-10000 Z\par
    // Record the first penalty's badness, shipped font rates and \pdfsavepos
    // before/after each W. Both words matched in each of the 66 original rows.
    // Receipt SHA-256: 0a65cb134ed12b87e0db3990cabfbc4f22e6f54c97b3a6b82840259366a999fd
    func testOriginalSignedThresholdsBadnessAndPhysicalWidths() throws {
        typealias Row = (badness: Int64, a: Int64, v: Int64, word: Int64, gap: Int64)
        let observed: [(delta: Int64, tfm: Row, explicit: Row)] = [
            (-70000, (60, -40, -20, 880732, 185590), (17, -40, -20, 880732, 185590)),
            (-58985, (2, -40, -20, 880732, 196605), (0, -40, -20, 880732, 196605)),
            (-58984, (2, -40, -20, 880732, 196606), (0, -40, -20, 880732, 196606)),
            (-58983, (2, -40, -20, 880732, 196607), (5, -40, -20, 880732, 196607)),
            (-53159, (0, -40, -20, 880732, 202431), (5, -40, -20, 880732, 202431)),
            (-53158, (0, -40, -20, 880732, 202432), (5, -40, -20, 880732, 202432)),
            (-53157, (4, -40, -20, 880732, 202433), (5, -40, -20, 880732, 202433)),
            (-40000, (4, -30, -20, 885647, 205760), (5, -30, -10, 890562, 195930)),
            (-13242, (4, -10, -10, 900393, 203026), (5, -10, -10, 900393, 203026)),
            (-13241, (4, -10, -10, 900393, 203027), (5, -10, 0, 905308, 193197)),
            (-11934, (4, -10, -10, 900393, 204334), (5, -10, 0, 905308, 194504)),
            (-11933, (4, -10, 0, 905308, 194505), (5, -10, 0, 905308, 194505)),
            ( -6636, (4, -10, 0, 905308, 199802), (5, -10, 0, 905308, 199802)),
            ( -6635, (4, -10, 0, 905308, 199803), (5, 0, 0, 910223, 189973)),
            ( -5981, (4, -10, 0, 905308, 200457), (5, 0, 0, 910223, 190627)),
            ( -5980, (4, 0, 0, 910223, 190628), (5, 0, 0, 910223, 190628)),
            (     0, (0, 0, 0, 910223, 196608), (0, 0, 0, 910223, 196608)),
            (  5980, (4, 0, 0, 910223, 202588), (5, 0, 0, 910223, 202588)),
            (  5981, (4, 10, 0, 915138, 192759), (5, 0, 0, 910223, 202589)),
            (  6635, (4, 10, 0, 915138, 193413), (5, 0, 0, 910223, 203243)),
            (  6636, (4, 10, 0, 915138, 193414), (5, 10, 0, 915138, 193414)),
            ( 11933, (4, 10, 0, 915138, 198711), (5, 10, 0, 915138, 198711)),
            ( 11934, (4, 10, 10, 920053, 188882), (5, 10, 0, 915138, 198712)),
            ( 13241, (4, 10, 10, 920053, 190189), (5, 10, 0, 915138, 200019)),
            ( 13242, (4, 10, 10, 920053, 190190), (5, 10, 10, 920053, 190190)),
            ( 40000, (4, 30, 20, 934799, 187456), (5, 30, 10, 929884, 197286)),
            ( 53157, (4, 40, 20, 939714, 190783), (5, 40, 20, 939714, 190783)),
            ( 53158, (0, 40, 20, 939714, 190784), (5, 40, 20, 939714, 190784)),
            ( 53159, (0, 40, 20, 939714, 190785), (5, 40, 20, 939714, 190785)),
            ( 58983, (2, 40, 20, 939714, 196609), (5, 40, 20, 939714, 196609)),
            ( 58984, (2, 40, 20, 939714, 196610), (0, 40, 20, 939714, 196610)),
            ( 58985, (2, 40, 20, 939714, 196611), (0, 40, 20, 939714, 196611)),
            ( 70000, (60, 40, 20, 939714, 207626), (17, 40, 20, 939714, 207626)),
        ]
        XCTAssertEqual(observed.count, 33)
        XCTAssertEqual(Set(observed.map(\.delta)).count, 33)
        for r in observed {
            for (kern, original): (Packing.Kern, Row) in [(.tfm, r.tfm), (.explicit, r.explicit)] {
                let actual = try Packing.evaluate(kern, shortfallSP: r.delta)
                let expected = Packing.Result(badness: original.badness, aRate: original.a, vRate: original.v,
                                              wordSP: original.word, gapSP: original.gap)
                XCTAssertEqual(actual, expected, "\(kern), delta = \(r.delta)sp")
                XCTAssertEqual(2 * actual.wordSP + actual.gapSP, 2_017_054 + r.delta)
            }
        }
    }

    func testRefusesUnmeasuredDeltasBeforeSignedArithmetic() {
        for delta: Int64 in [.min, -70_001, -5_982, -1, 1, 5_982, 70_001, .max] {
            for kern: Packing.Kern in [.tfm, .explicit] {
                XCTAssertThrowsError(try Packing.evaluate(kern, shortfallSP: delta)) {
                    XCTAssertEqual($0 as? Packing.Unsupported, .unwitnessedShortfall)
                }
            }
        }
    }
}
