/// Test-target packing reference for 21 observed plain pdfTeX cmr10 ABAB lines.
/// Not Baren runtime, paragraph scoring, font setup, or PDF support.
enum StockCMRMixedABPackingReference {
    struct Configuration: Equatable {
        let autoexpand: Bool
        let stretchLimit: Int64
        let shrinkLimit: Int64
        let step: Int64
    }

    struct Glyph: Equatable {
        let slot: UInt8
        let metricSHA256: String
        let sizeSP: Int64
        let naturalAdvanceSP: Int64
        let weight: Int64
    }

    enum Node: Equatable {
        case glyph(Glyph)
        case finiteNormalGlue(widthSP: Int64, stretchSP: Int64, shrinkSP: Int64)
        case kern(Int64)
        case unsupported
    }

    enum Unsupported: Error, Equatable {
        case unsupportedConfiguration
        case unsupportedLineShape
        case unsupportedStockMetric
        case unsupportedWeight
        case unsupportedGlue
        case outsideMeasuredRange
        case unwitnessedGlueShortfallPair
    }

    struct Result: Equatable {
        let stretchCapacitySP: Int64
        let shrinkCapacitySP: Int64
        let glyphRates: [Int64]
        let wordAdvanceSP: Int64
        let glueAdjustmentSP: Int64
    }

    private static let stockTFM = "87f2d8981927644cbecaf3d639e96e348ea4e7be49d8804468bd8ba9ff3f5244"
    private static let stock = Configuration(autoexpand: true, stretchLimit: 40, shrinkLimit: 40, step: 10)

    // Exact witnesses only: 19 ordinary-glue cases (zero and nine signed
    // magnitudes) plus two narrow-glue endpoints. Interior values and the
    // same endpoint under the other glue setting are not observations here.
    private static let observedNormalGlueMagnitudes: Set<Int64> = [
        0, 13_025, 13_026, 25_993, 25_994, 83_885, 83_886, 115_783, 115_784, 115_785,
    ]

    /// Takes the natural-width shortfall for a previously selected line, in SP.
    /// Glyph capacity, actual physical glyph width, and the glue residual are
    /// deliberately separate. No kern, discretionary, or arbitrary weight
    /// model can be inferred here from the original's narrow ABAB evidence.
    static func pack(_ nodes: [Node], configuration: Configuration, shortfallSP: Int64) throws -> Result {
        guard configuration == stock else { throw Unsupported.unsupportedConfiguration }
        guard shortfallSP >= -125_784, shortfallSP <= 125_784 else { throw Unsupported.outsideMeasuredRange }
        guard nodes.count == 9 else { throw Unsupported.unsupportedLineShape }
        guard case let .finiteNormalGlue(widthSP, stretchSP, shrinkSP) = nodes[4],
              widthSP == 196_608, stretchSP == shrinkSP,
              stretchSP == 20_000 || stretchSP == 250_000 else { throw Unsupported.unsupportedGlue }

        var glyphs: [Glyph] = []
        for index in [0, 1, 2, 3, 5, 6, 7, 8] {
            let a = glyphs.count.isMultiple(of: 2)
            guard case let .glyph(glyph) = nodes[index], glyph.slot == (a ? 65 : 66) else {
                throw Unsupported.unsupportedLineShape
            }
            guard glyph.metricSHA256 == stockTFM, glyph.sizeSP == 655_360,
                  glyph.naturalAdvanceSP == (a ? 491_521 : 464_215) else { throw Unsupported.unsupportedStockMetric }
            guard glyph.weight == (a ? 1_000 : 500) else { throw Unsupported.unsupportedWeight }
            glyphs.append(glyph)
        }

        let magnitudeSP = abs(shortfallSP)
        let hasWitness = stretchSP == 250_000
            ? observedNormalGlueMagnitudes.contains(magnitudeSP)
            : magnitudeSP == 125_784
        guard hasWitness else { throw Unsupported.unwitnessedGlueShortfallPair }

        let stretch = glyphs.reduce(Int64(0)) { sum, glyph in
            let gain = advance(glyph, atRate: stock.stretchLimit) - glyph.naturalAdvanceSP
            return sum + rounded(gain * glyph.weight, by: 1_000)
        }
        let shrink = glyphs.reduce(Int64(0)) { sum, glyph in
            let loss = glyph.naturalAdvanceSP - advance(glyph, atRate: -stock.shrinkLimit)
            return sum + rounded(loss * glyph.weight, by: 1_000)
        }

        let sign: Int64 = shortfallSP < 0 ? -1 : 1
        let capacity = sign > 0 ? stretch : shrink
        let axisLimit = sign > 0 ? stock.stretchLimit : stock.shrinkLimit
        let ratio = min(1_000, rounded(magnitudeSP * 1_000, by: capacity))
        let glyphRates = glyphs.map { glyph in
            let request = rounded(ratio * axisLimit * glyph.weight, by: 1_000_000)
            return sign * stock.step * rounded(request, by: stock.step)
        }

        let word = zip(glyphs.prefix(4), glyphRates.prefix(4)).reduce(Int64(0)) { sum, item in
            sum + advance(item.0, atRate: item.1)
        }
        let naturalWord = glyphs.prefix(4).reduce(Int64(0)) { $0 + $1.naturalAdvanceSP }
        let residual = shortfallSP - 2 * (word - naturalWord)
        guard (-shrinkSP...stretchSP).contains(residual) else { throw Unsupported.outsideMeasuredRange }
        return Result(
            stretchCapacitySP: stretch,
            shrinkCapacitySP: shrink,
            glyphRates: glyphRates,
            wordAdvanceSP: word,
            glueAdjustmentSP: residual
        )
    }

    private static func advance(_ glyph: Glyph, atRate rate: Int64) -> Int64 {
        rounded(glyph.naturalAdvanceSP * (1_000 + rate), by: 1_000)
    }

    // All operands are bounded by the validated fixture before arithmetic.
    // Work on magnitude, since signed Int division truncates toward zero.
    private static func rounded(_ numerator: Int64, by denominator: Int64) -> Int64 {
        let magnitude = (abs(numerator) + denominator / 2) / denominator
        return numerator < 0 ? -magnitude : magnitude
    }
}
