// Test-only reference for observed and derived stock pdfTeX arithmetic.
// No product or parser callers and no paragraph-break implementation.
struct PDFTeXCMExpansionReference {
    enum Mode: Equatable {
        case disabled, packOnly, scoreAndPack
    }

    enum Failure: Error, Equatable {
        case unsupportedStockMetric
        case unsupportedConfiguration
        case unsupportedWeight
        case mixedWeights
        case dimensionOutsideProfile
        case unwitnessedIntermediateRounding
        case unwitnessedStepBoundary
    }

    struct Configuration: Equatable {
        var stretch: Int64 = 40
        var shrink: Int64 = 40
        var step: Int64 = 10
        var autoExpand = true
    }

    struct Run {
        var glyphCount: Int64
        var texSlot: UInt8 = 65
        var naturalAdvanceSP: Int64 = 491_521 // measured cmr10 slot 65, at 10 pt
        var weight: Int64 = 1_000
        var configuration = Configuration()
    }

    private static let naturalAdvance: Int64 = 491_521
    private static let maxWidth: Int64 = 134_217_727
    private static let supportedSteps: [Int64] = [-40, -30, -20, -10, 0, 10, 20, 30, 40]

    // The stock dimensions and fixed ratios keep the bounded operands within Int64.
    // Some supported exact steps are derived rather than observed in the fixture.
    // Work from magnitude and reapply the sign: Swift's / truncates toward zero.
    private static func roundNearest(_ numerator: Int64, over denominator: Int64) -> Int64 {
        let magnitude = abs(numerator)
        let quotient = magnitude / denominator
        let rounded = quotient + (magnitude % denominator >= (denominator + 1) / 2 ? 1 : 0)
        return numerator < 0 ? -rounded : rounded
    }

    static func stockAdvance(rate: Int64) throws -> Int64 {
        guard supportedSteps.contains(rate) else { throw Failure.unwitnessedStepBoundary }
        return roundNearest(naturalAdvance * (1_000 + rate), over: 1_000)
    }

    private static func capacity(_ runs: [Run], at shortfall: Int64) throws -> Int64 {
        guard (-maxWidth...maxWidth).contains(shortfall), !runs.isEmpty else {
            throw Failure.dimensionOutsideProfile
        }
        var count: Int64 = 0
        var weight: Int64? = nil
        for run in runs {
            guard run.texSlot == 65, run.naturalAdvanceSP == naturalAdvance else {
                throw Failure.unsupportedStockMetric
            }
            guard run.configuration == Configuration() else { throw Failure.unsupportedConfiguration }
            guard run.weight == 0 || run.weight == 1_000 else { throw Failure.unsupportedWeight }
            if let first = weight, first != run.weight { throw Failure.mixedWeights }
            guard run.glyphCount > 0,
                  run.glyphCount <= maxWidth / naturalAdvance - count else {
                throw Failure.dimensionOutsideProfile
            }
            count += run.glyphCount
            weight = run.weight
        }
        guard weight == 1_000 else { return 0 }
        if shortfall > 0 {
            return count * (try stockAdvance(rate: 40) - naturalAdvance)
        }
        return count * (naturalAdvance - (try stockAdvance(rate: -40)))
    }

    static func scoredShortfall(_ shortfall: Int64, mode: Mode, runs: [Run]) throws -> Int64 {
        // None and packing-only must preserve line selection (and avoid validating runs).
        guard mode == .scoreAndPack, shortfall != 0 else { return shortfall }
        let maxDelta = try capacity(runs, at: shortfall)
        let demand = abs(shortfall)
        // Tests separate the observed shrink cases from derived signed,
        // capacity-boundary and integer-truncation checks. This is not a
        // paragraph-break score or a statement about unmeasured configurations.
        let remaining = maxDelta > demand ? (maxDelta / 4) / 2 : demand - maxDelta
        return shortfall < 0 ? -remaining : remaining
    }

    static func selectedRate(_ shortfall: Int64, mode: Mode, runs: [Run],
                             absorbsPositiveGapWithInfiniteGlue: Bool = false) throws -> Int64 {
        guard mode != .disabled, shortfall != 0,
              !(absorbsPositiveGapWithInfiniteGlue && shortfall > 0) else { return 0 }
        let maxDelta = try capacity(runs, at: shortfall)
        guard maxDelta != 0 else { return 0 }

        let perMilleOfCapability = min(1_000, max(-1_000, roundNearest(shortfall * 1_000, over: maxDelta)))
        let weightedRequest = perMilleOfCapability * 40
        // Evaluate only exact supported steps: no claim for a fractional
        // intermediate or a value requiring pdfTeX's nearest-step decision.
        guard weightedRequest % 1_000 == 0 else { throw Failure.unwitnessedIntermediateRounding }
        let request = weightedRequest / 1_000
        guard request % 10 == 0 else { throw Failure.unwitnessedStepBoundary }
        return request
    }
}
