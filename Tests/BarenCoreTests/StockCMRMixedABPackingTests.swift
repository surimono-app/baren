import XCTest

final class StockCMRMixedABPackingTests: XCTestCase {
    private typealias Packing = StockCMRMixedABPackingReference
    private let base = Packing.Configuration(autoexpand: true, stretchLimit: 40, shrinkLimit: 40, step: 10)

    // Original pdfTeX 1.40.29 plain-cmr10, unboxed; rows are observed,
    // not generated from this Swift implementation. Receipt SHA-256:
    // 0f3f75725742aa6fdebb1a23537b7e7424ed663d8cb2450d6eff3254a0dc79d1 (normal glue);
    // 5294f4099ac305c2b682f63ff7e1ddeee055d0331a34210ada0bb049c83df8d9 (narrow glue).
    func testOriginalSignedThresholdsAndPhysicalWidths() throws {
        let observed: [(delta: Int64, glue: Int64, a: Int64, b: Int64, word: Int64, gap: Int64)] = [
            (-115785, 250000, -40, -20, 1853582, 196603),
            (-115784, 250000, -40, -20, 1853582, 196604),
            (-115783, 250000, -40, -20, 1853582, 196605),
            (-83886, 250000, -30, -20, 1863412, 208842),
            (-83885, 250000, -30, -10, 1872696, 190275),
            (-25994, 250000, -10, -10, 1892358, 208842),
            (-25993, 250000, -10, 0, 1901642, 190275),
            (-13026, 250000, -10, 0, 1901642, 203242),
            (-13025, 250000, 0, 0, 1911472, 183583),
            (0, 250000, 0, 0, 1911472, 196608),
            (13025, 250000, 0, 0, 1911472, 209633),
            (13026, 250000, 10, 0, 1921302, 189974),
            (25993, 250000, 10, 0, 1921302, 202941),
            (25994, 250000, 10, 10, 1930586, 184374),
            (83885, 250000, 30, 10, 1950248, 202941),
            (83886, 250000, 30, 20, 1959532, 184374),
            (115783, 250000, 40, 20, 1969362, 196611),
            (115784, 250000, 40, 20, 1969362, 196612),
            (115785, 250000, 40, 20, 1969362, 196613),
            (-125784, 20000, -40, -20, 1853582, 186604),
            (125784, 20000, 40, 20, 1969362, 206612),
        ]
        XCTAssertEqual(observed.count, 21)
        for r in observed {
            let result = try Packing.pack(nodes(glue: r.glue), configuration: base, shortfallSP: r.delta)
            XCTAssertEqual(result.stretchCapacitySP, 115_784, "stretch capacity at \(r.delta)")
            XCTAssertEqual(result.shrinkCapacitySP, 115_784, "shrink capacity at \(r.delta)")
            XCTAssertEqual(result.glyphRates, Array(repeating: [r.a, r.b], count: 4).flatMap { $0 }, "rates at \(r.delta)")
            XCTAssertEqual(result.wordAdvanceSP, r.word, "advance at \(r.delta)")
            XCTAssertEqual(result.glueAdjustmentSP, r.gap - 196_608, "glue at \(r.delta)")
            XCTAssertEqual(2 * result.wordAdvanceSP + 196_608 + result.glueAdjustmentSP, 4_019_552 + r.delta)
        }
    }

    func testRoundingAndGlueDoNotCollapseIntoOneLineScale() throws {
        let directions: [Int64] = [-1, 1]
        for sign in directions {
            let below = try Packing.pack(nodes(), configuration: base, shortfallSP: sign * 25_993)
            let tie = try Packing.pack(nodes(), configuration: base, shortfallSP: sign * 25_994)
            XCTAssertEqual(Array(below.glyphRates.prefix(2)), [sign * 10, 0])
            XCTAssertEqual(Array(tie.glyphRates.prefix(2)), [sign * 10, sign * 10])
            XCTAssertEqual(below.glueAdjustmentSP, sign * 6_333)
            XCTAssertEqual(tie.glueAdjustmentSP, sign * -12_234)
        }
    }

    func testRefusesUnmeasuredNodesMetricsWeightsAndGlue() throws {
        var changed = nodes()
        changed.insert(.kern(-72_819), at: 1)
        expectRefusal(changed, .unsupportedLineShape)

        changed = nodes()
        changed[3] = .unsupported
        expectRefusal(changed, .unsupportedLineShape)

        let mutations: [(Packing.Glyph, Packing.Unsupported)] = [
            (glyph(86, 491_521, 500), .unsupportedLineShape), // V; separate TFM witness.
            (glyph(65, 491_520, 1_000), .unsupportedStockMetric), // Width off by 1sp.
            (glyph(65, 491_521, 1_000, fingerprint: String(repeating: "0", count: 64)), .unsupportedStockMetric),
            (glyph(65, 491_521, 1_000, size: 655_361), .unsupportedStockMetric),
            (glyph(65, 491_521, 500), .unsupportedWeight),
            (glyph(65, 491_521, 333), .unsupportedWeight),
        ]
        for (mutated, why) in mutations {
            changed = nodes()
            changed[0] = .glyph(mutated)
            expectRefusal(changed, why)
        }
        changed = nodes()
        changed[4] = .finiteNormalGlue(widthSP: 196_608, stretchSP: 20_000, shrinkSP: 250_000)
        expectRefusal(changed, .unsupportedGlue)
        changed[4] = .finiteNormalGlue(widthSP: 196_607, stretchSP: 250_000, shrinkSP: 250_000)
        expectRefusal(changed, .unsupportedGlue)
        changed[4] = .unsupported // Includes infinite-order/extra glues.
        expectRefusal(changed, .unsupportedGlue)
        expectRefusal(Array(nodes().dropLast()), .unsupportedLineShape)
    }

    func testRefusesUnmeasuredConfigurationAndBoundsWithoutIntegerTrap() throws {
        for c in [
            Packing.Configuration(autoexpand: false, stretchLimit: 40, shrinkLimit: 40, step: 10),
            Packing.Configuration(autoexpand: true, stretchLimit: 41, shrinkLimit: 40, step: 10),
            Packing.Configuration(autoexpand: true, stretchLimit: 40, shrinkLimit: 50, step: 10),
            Packing.Configuration(autoexpand: true, stretchLimit: 40, shrinkLimit: 40, step: 5),
        ] {
            XCTAssertThrowsError(try Packing.pack(nodes(), configuration: c, shortfallSP: 0)) {
                XCTAssertEqual($0 as? Packing.Unsupported, .unsupportedConfiguration)
            }
        }
        for d in [Int64.min, -125_785, 125_785, Int64.max] {
            XCTAssertThrowsError(try Packing.pack(nodes(), configuration: base, shortfallSP: d)) {
                XCTAssertEqual($0 as? Packing.Unsupported, .outsideMeasuredRange)
            }
        }
    }

    func testRefusesUnobservedShortfallsOrWitnessesWithTheOtherGlue() throws {
        // Correct-looking interior arithmetic is not a substitute for observation.
        for d: Int64 in [-120_000, -1, 1, 13_024, 13_027, 120_000] {
            XCTAssertThrowsError(try Packing.pack(nodes(), configuration: base, shortfallSP: d)) {
                XCTAssertEqual($0 as? Packing.Unsupported, .unwitnessedGlueShortfallPair)
            }
        }
        for sign: Int64 in [-1, 1] {
            for (glue, d): (Int64, Int64) in [(250_000, 125_784), (20_000, 13_026), (20_000, 125_783)] {
                XCTAssertThrowsError(try Packing.pack(nodes(glue: glue), configuration: base, shortfallSP: sign * d)) {
                    XCTAssertEqual($0 as? Packing.Unsupported, .unwitnessedGlueShortfallPair)
                }
            }
        }
    }

    private func expectRefusal(_ input: [Packing.Node], _ why: Packing.Unsupported, line: UInt = #line) {
        XCTAssertThrowsError(try Packing.pack(input, configuration: base, shortfallSP: 0), line: line) {
            XCTAssertEqual($0 as? Packing.Unsupported, why, line: line)
        }
    }

    private func nodes(glue: Int64 = 250_000) -> [Packing.Node] {
        let a = Packing.Node.glyph(glyph(65, 491_521, 1_000))
        let b = Packing.Node.glyph(glyph(66, 464_215, 500))
        return [a, b, a, b, .finiteNormalGlue(widthSP: 196_608, stretchSP: glue, shrinkSP: glue), a, b, a, b]
    }

    private func glyph(
        _ slot: UInt8, _ width: Int64, _ weight: Int64,
        fingerprint: String = "87f2d8981927644cbecaf3d639e96e348ea4e7be49d8804468bd8ba9ff3f5244",
        size: Int64 = 655_360
    ) -> Packing.Glyph {
        Packing.Glyph(slot: slot, metricSHA256: fingerprint, sizeSP: size, naturalAdvanceSP: width, weight: weight)
    }
}
