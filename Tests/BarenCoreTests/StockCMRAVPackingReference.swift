import BarenParagraph

/// Test-only reference. A forced first line of two identical cmr10 AV words
/// separated by one 3pt glue with 20,000sp finite stretch and shrink.
/// Only kern provenance and the observed signed shortfalls vary. No runtime
/// font expansion, break selection, or PDF transform is implemented here.
enum StockCMRAVPackingReference {
    enum Kern { case tfm, explicit }
    enum Unsupported: Error { case unwitnessedShortfall }

    struct Result: Equatable {
        let badness: Int64
        let aRate: Int64
        let vRate: Int64
        let wordSP: Int64
        let gapSP: Int64
    }

    private static let magnitudes: Set<UInt64> = [
        0, 5_980, 5_981, 6_635, 6_636, 11_933, 11_934, 13_241, 13_242, 40_000,
        53_157, 53_158, 53_159, 58_983, 58_984, 58_985, 70_000,
    ]

    /// Measured cmr10 (10pt): A and V have the same natural advance. The
    /// explicit kern is intentionally identical in SP to the TFM pair kern.
    static func evaluate(_ kern: Kern, shortfallSP: Int64) throws -> Result {
        guard magnitudes.contains(shortfallSP.magnitude) else { throw Unsupported.unwitnessedShortfall }
        let demand = abs(shortfallSP)
        let sign: Int64 = shortfallSP < 0 ? -1 : 1
        let natural: Int64 = 491_521
        let kernSP: Int64 = -72_819
        let limit: Int64 = 40
        let step: Int64 = 10
        let gain = abs(try PDFTeXCMExpansionReference.stockAdvance(rate: sign * limit) - natural)
        let weightedV = rounded(gain * 500, by: 1_000)
        // Only the negative TFM kern reduces the available per-word gain
        // here. The actual kern in the packed word stays -72,819sp either way.
        let kernCost = kern == .tfm ? rounded(-kernSP * limit, by: 1_000) : 0
        let capacity = 2 * (gain + weightedV - kernCost)

        // Scoring takes a half-step estimate when there is spare capacity,
        // not the glue residual that remains after selecting physical rates.
        let scored: Int64
        if demand == 0 { scored = 0 }
        else if demand < capacity { scored = capacity / (limit / step) / 2 }
        else { scored = demand - capacity }
        let badness = TeXLineBreaker.badness(scored, available: 20_000)
        let ratio = min(1_000, rounded(demand * 1_000, by: capacity))
        func rate(_ weight: Int64) -> Int64 {
            let request = rounded(ratio * limit * weight, by: 1_000_000)
            return sign * step * rounded(request, by: step)
        }
        let a = rate(1_000)
        let v = rate(500)
        let word = try PDFTeXCMExpansionReference.stockAdvance(rate: a)
            + PDFTeXCMExpansionReference.stockAdvance(rate: v) + kernSP
        let residual = shortfallSP - 2 * (word - (2 * natural + kernSP))
        return Result(badness: badness, aRate: a, vRate: v, wordSP: word, gapSP: 196_608 + residual)
    }

    // Nonnegative operands only, bounded by the fixed profile and witness set.
    private static func rounded(_ numerator: Int64, by denominator: Int64) -> Int64 {
        (numerator + denominator / 2) / denominator
    }
}
