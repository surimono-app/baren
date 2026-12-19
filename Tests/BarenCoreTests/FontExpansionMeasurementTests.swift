import XCTest
@testable import BarenCore

final class FontExpansionMeasurementTests: XCTestCase {
    // pdfTeX (DVI and PDF), font at10pt, \pdfadjustspacing=2,
    // \parfillskip=0pt, \hsize=\wd0 + delta sp for \setbox0=\hbox{text}.
    // End minus start from delayed writes of \pdflastxpos at \pdfsavepos.
    func testPhysicalSpans() throws {
        let deltas: [Int64] = [-100000, -7500, -1234, -246, -10, 0, 10, 246, 1234, 7500, 100000]
        let samples: [(String, String, Int, Int, FontExpansion, [Int64])] = [
            ("cmr10", "A", 1000, 1000, .init(stretch: 20, shrink: 20, step: 1),
             [481691, 484148, 490046, 491029, 491521, 491521, 491521, 492013, 492996, 498894, 501351]),
            ("cmr10", "AV", 1000, 1000, .init(stretch: 20, shrink: 20, step: 1),
             [890563, 902359, 909239, 910223, 910223, 910223, 910223, 910223, 911207, 918087, 929883]),
            ("cmr10", "AV", 1000, 500, .init(stretch: 40, shrink: 40, step: 10),
             [880732, 900393, 910223, 910223, 910223, 910223, 910223, 910223, 910223, 920053, 939714]),
            ("cmr10", "AV", 500, 1000, .init(stretch: 40, shrink: 40, step: 10),
             [880732, 900393, 910223, 910223, 910223, 910223, 910223, 910223, 910223, 920053, 939714]),
            ("cmr10", "AV", 500, 333, .init(stretch: 20, shrink: 10, step: 5),
             [905307, 905307, 910223, 910223, 910223, 910223, 910223, 910223, 910223, 917596, 917596]),
            ("cmr10", "AV", 0, 1000, .init(stretch: 20, shrink: 10, step: 5),
             [905308, 905308, 907765, 910223, 910223, 910223, 910223, 910223, 912681, 917596, 920053]),
            ("cmr10", "AV", 1000, 0, .init(stretch: 20, shrink: 10, step: 5),
             [905308, 905308, 907765, 910223, 910223, 910223, 910223, 910223, 912681, 920053, 920053]),
            ("cmssbx10", "AV", 750, 300, .init(stretch: 20, shrink: 20, step: 1),
             [871007, 872449, 879658, 881100, 881100, 881100, 881100, 881100, 882542, 889751, 891193]),
            ("cmr10", "AfiV", 750, 300, .init(stretch: 20, shrink: 20, step: 1),
             [1329528, 1339431, 1346276, 1347132, 1347132, 1347132, 1347132, 1347132, 1347988, 1354833, 1364736]),
            ("cmr10", "office", 1000, 1000, .init(stretch: 20, shrink: 20, step: 1),
             [1427231, 1449077, 1454902, 1456358, 1456358, 1456358, 1456358, 1456358, 1457814, 1463639, 1485485]),
            ("cmr10", "AVATAR", 1000, 1000, .init(stretch: 20, shrink: 20, step: 1),
             [2608518, 2658185, 2666952, 2666952, 2666952, 2666952, 2666952, 2666952, 2666952, 2675719, 2725386]),
            ("cmss12", "AVATAR", 800, 500, .init(stretch: 30, shrink: 20, step: 5),
             [2274634, 2304354, 2314967, 2314967, 2314967, 2314967, 2314967, 2314967, 2314967, 2325580, 2378647]),
            ("cmr10", "A", 500, 0, .init(stretch: 20, shrink: 10, step: 5),
             [489063, 489063, 489063, 491521, 491521, 491521, 491521, 491521, 493979, 496436, 496436]),
            ("cmr10", "A", 333, 0, .init(stretch: 10, shrink: 0, step: 1),
             [491521, 491521, 491521, 491521, 491521, 491521, 491521, 491521, 492996, 492996, 492996]),
        ]
        for (name, text, a, v, font, expected) in samples {
            let face = try StockTextFace.select(.computerModern(name), at: 655_360)
            let glyphs = try face.shape(text, at: 655_360).glyphs
            let instance = FontInstance(name: name, size: 655_360)
            let run = try FontExpansionMeasurement(glyphs, in: instance, font: font, codes: [
                ExpansionCharacter(font: instance, slot: 65): a, ExpansionCharacter(font: instance, slot: 86): v
            ])
            let spans = try deltas.map { delta -> Int64 in
                let ratio = try FontExpansionMeasurement.ratio(shortfallSP: delta, capacity: run.capacity)
                return try run.placements(ratio: ratio).reduce(0) { $0 + $1.advanceSP + $1.glyph.kernAfter }
            }
            XCTAssertEqual(spans, expected, "\(name) \(text), A=\(a) V=\(v)")
        }
    }

    func testTiesAndKernWeight() throws {
        let instance = FontInstance(name: "cmr10", size: 655_360)
        let font = FontExpansion(stretch: 20, shrink: 20, step: 1)
        let glyphs = [StockTextGlyph(slot: 65, text: "A", width: 525, kernAfter: -125),
                      StockTextGlyph(slot: 86, text: "V", width: 225, kernAfter: 200)]
        let run = try FontExpansionMeasurement(glyphs, in: instance, font: font, codes: [
            ExpansionCharacter(font: instance, slot: 65): 500,
            ExpansionCharacter(font: FontInstance(name: "cmr10", size: 327_680), slot: 86): 0
        ])
        // (+11, -3, +5) and (-10, +2, -4). The trailing boundary
        // kern is not between two glyphs and cannot contribute.
        XCTAssertEqual(run.capacity.stretchSP, 9)
        XCTAssertEqual(run.capacity.shrinkSP, 8)
        XCTAssertEqual(try run.placements(ratio: 1000).map(\.rate), [10, 20])
        XCTAssertEqual(try run.placements(ratio: -1000).map(\.rate), [-10, -20])
        XCTAssertThrowsError(try run.placements(ratio: 1001))
    }

    func testBothStepTiesRoundAwayFromZero() throws {
        let run = try FontExpansionMeasurement([StockTextGlyph(slot: 65, text: "A", width: 491_521)],
            in: .init(name: "cmr10", size: 655_360), font: .init(stretch: 40, shrink: 40, step: 10), codes: [:])
        // 125/1000 of 40 gives a request of exactly 5, halfway to step 10.
        XCTAssertEqual(try run.placements(ratio: 125).first?.rate, 10)
        XCTAssertEqual(try run.placements(ratio: -125).first?.rate, -10)
    }

    func testDisabledDirectionAndCapacityGuard() throws {
        let ratio = FontExpansionMeasurement.ratio
        XCTAssertEqual(try ratio(-50, .init(stretchSP: 60, shrinkSP: 0)), 0)
        XCTAssertEqual(try ratio(1, .init(stretchSP: 2000, shrinkSP: 0)), 1)
        XCTAssertEqual(try ratio(-1, .init(stretchSP: 0, shrinkSP: 2000)), -1)
        XCTAssertEqual(try ratio(2, .init(stretchSP: Int64(Int32.max) / 10 - 1, shrinkSP: 1)), 0)
        XCTAssertThrowsError(try ratio(2, .init(stretchSP: Int64(Int32.max) / 10, shrinkSP: 1)))
    }
}
