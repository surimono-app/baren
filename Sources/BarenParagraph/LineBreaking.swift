/// Horizontal glue evaluated in scaled points. The four stretch orders
/// and the four shrink orders are independent TeX quantities.
///
/// - Experimental: This declaration can change in a minor release.
public struct LineElasticity: Sendable, Equatable {
    private(set) var valid = true
    var stretch: (Int64, Int64, Int64, Int64) = (0, 0, 0, 0)
    var shrink: (Int64, Int64, Int64, Int64) = (0, 0, 0, 0)

    public init() {}

    /// The observable result of an actual hpack or vpack. Empty lists and
    /// infinite-order glue have zero badness. Insufficient normal shrink has
    /// TeX's last_badness sentinel, not the line breaker's rejection value.
    public func packingBadness(shortfallSP: Int64, hasNodes: Bool) throws -> Int64 {
        guard valid, shortfallSP != Int64.min else { throw ParagraphBreakError.inputOutsideProfile }
        guard hasNodes, shortfallSP != 0 else { return 0 }
        let selected = dominant(stretching: shortfallSP > 0)
        guard selected.order == 0 else { return 0 }
        if shortfallSP < 0, -shortfallSP > selected.available { return 1_000_000 }
        return TeXLineBreaker.badness(abs(shortfallSP), available: selected.available)
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.valid == rhs.valid && lhs.stretch == rhs.stretch && lhs.shrink == rhs.shrink
    }

    public mutating func add(_ glue: TeXGlue) {
        guard valid, glue.isTeXDimension else { valid = false; return }
        // A single segment cannot contain more than the job's node budget.
        // Checking the accumulator keeps public callers from overflowing it.
        guard fitsSegment else { valid = false; return }
        addValidated(glue)
    }

    // Cumulative paragraph totals span at most 8192 independently bounded segments.
    fileprivate mutating func addValidated(_ glue: TeXGlue) {
        switch glue.stretch.order {
        case 1: stretch.1 += glue.stretch.amountSP
        case 2: stretch.2 += glue.stretch.amountSP
        case 3: stretch.3 += glue.stretch.amountSP
        default: stretch.0 += glue.stretch.amountSP
        }
        switch glue.shrink.order {
        case 1: shrink.1 += glue.shrink.amountSP
        case 2: shrink.2 += glue.shrink.amountSP
        case 3: shrink.3 += glue.shrink.amountSP
        default: shrink.0 += glue.shrink.amountSP
        }
    }

    var fitsSegment: Bool {
        let range: ClosedRange<Int64> = -(1 << 43)...(1 << 43)
        return range.contains(stretch.0) && range.contains(stretch.1) && range.contains(stretch.2)
            && range.contains(stretch.3) && range.contains(shrink.0) && range.contains(shrink.1)
            && range.contains(shrink.2) && range.contains(shrink.3)
    }

    static func + (a: Self, b: Self) -> Self {
        var v = Self()
        v.stretch = (a.stretch.0+b.stretch.0, a.stretch.1+b.stretch.1, a.stretch.2+b.stretch.2, a.stretch.3+b.stretch.3)
        v.shrink = (a.shrink.0+b.shrink.0, a.shrink.1+b.shrink.1, a.shrink.2+b.shrink.2, a.shrink.3+b.shrink.3)
        return v
    }

    static func - (a: Self, b: Self) -> Self {
        var v = Self()
        v.stretch = (a.stretch.0-b.stretch.0, a.stretch.1-b.stretch.1, a.stretch.2-b.stretch.2, a.stretch.3-b.stretch.3)
        v.shrink = (a.shrink.0-b.shrink.0, a.shrink.1-b.shrink.1, a.shrink.2-b.shrink.2, a.shrink.3-b.shrink.3)
        return v
    }

    /// The measured list fits if its finite shrink covers the shortfall
    /// or a higher order has a nonzero signed total. Equal and opposite
    /// glues of the same order cancel before this decision.
    package func canShrink(by required: Int64) throws -> Bool {
        guard valid else { throw ParagraphBreakError.inputOutsideProfile }
        let capacity = dominant(stretching: false)
        return capacity.order != 0 || required <= capacity.available
    }

    package func dominant(stretching: Bool) -> (order: Int, available: Int64) {
        let v = stretching ? stretch : shrink
        if v.3 != 0 { return (3, v.3) }
        if v.2 != 0 { return (2, v.2) }
        if v.1 != 0 { return (1, v.1) }
        return (0, v.0)
    }
}

/// A segment ending at a potential line break. Its leading space vanishes
/// when the segment starts a line. A discretionary glyph is present only
/// if this breakpoint is selected.
///
/// - Experimental: This declaration can change in a minor release.
public struct DiscretionaryStartWidths: Sendable {
    /// Correction to natural width if this line starts inside a ligature or
    /// kern pair interrupted by the preceding discretionary.
    public let suffixCorrectionSP: Int64
    /// Index zero describes a line ending at the next break inside the same word.
    public let interiorCorrectionsSP: [Int64]
    public init(suffixCorrectionSP: Int64, interiorCorrectionsSP: [Int64]) {
        self.suffixCorrectionSP = suffixCorrectionSP
        self.interiorCorrectionsSP = interiorCorrectionsSP
    }

    public func correction(afterSegments count: Int) -> Int64 {
        guard count > 0, count <= interiorCorrectionsSP.count else { return suffixCorrectionSP }
        return interiorCorrectionsSP[count-1]
    }
}

/// - Experimental: This declaration can change in a minor release.
public struct LineSegment: Sendable {
    public let widthSP: Int64
    public let leading: TeXGlue
    public let additionalLeading: [TeXGlue]
    public let internalGlue: LineElasticity
    // Internal math glue affects line width and badness, but cannot
    // change which glyph is exposed at either end of the segment.
    package var hasFixedMathEdges = false
    var hasStableInternalEdges: Bool { hasFixedMathEdges || internalGlue == LineElasticity() }
    public let penalty: Int64
    public let hyphenWidthSP: Int64?
    /// A nonempty post-break list (even one with zero width) protects the
    /// original leading glue from removal when this breakpoint is chosen.
    public let postBreakWidthSP: Int64?
    public let automaticHyphen: Bool
    /// A segment containing only a penalty and discardable nodes, such as
    /// mathoff. TeX drops it when resuming a line at an earlier breakpoint.
    public let discardableAtLineStart: Bool
    public let discretionaryStart: DiscretionaryStartWidths?

    public init(widthSP: Int64, leading: TeXGlue = .init(), internalGlue: LineElasticity = .init(),
                additionalLeading: [TeXGlue] = [], penalty: Int64 = 0, hyphenWidthSP: Int64? = nil, postBreakWidthSP: Int64? = nil, automaticHyphen: Bool = false,
                discretionaryStart: DiscretionaryStartWidths? = nil, discardableAtLineStart: Bool = false) {
        self.widthSP = widthSP
        self.leading = leading
        self.additionalLeading = additionalLeading
        self.internalGlue = internalGlue
        self.penalty = penalty
        self.hyphenWidthSP = hyphenWidthSP
        self.postBreakWidthSP = postBreakWidthSP
        self.automaticHyphen = automaticHyphen
        self.discardableAtLineStart = discardableAtLineStart
        self.discretionaryStart = discretionaryStart
    }

    fileprivate var isOrdinaryWord: Bool {
        !discardableAtLineStart && hyphenWidthSP == nil && penalty == 0 && additionalLeading.isEmpty
            && internalGlue == LineElasticity() && hasFixedMarginEdges
    }

    // The caller has checked that any discretionary has three empty
    // lists. Its zero pre-break width still marks a flagged breakpoint.
    fileprivate var hasFixedMarginEdges: Bool {
        (hyphenWidthSP ?? 0) == 0 && postBreakWidthSP == nil && discretionaryStart == nil
            && !automaticHyphen && hasStableInternalEdges
    }

    // A discretionary followed immediately by glue offers two distinct
    // breakpoints. Only the flagged break uses the pre-break list.
    fileprivate func isGlueAfterDiscretionary(_ previous: LineSegment, allowManual: Bool = false) -> Bool {
        discardableAtLineStart && penalty == 0 && widthSP == 0 && leading == TeXGlue() &&
            additionalLeading.isEmpty && hyphenWidthSP == nil && hasFixedMarginEdges &&
            !previous.discardableAtLineStart && ((previous.hyphenWidthSP == 0 && previous.hasFixedMarginEdges) ||
                (allowManual && (previous.hyphenWidthSP ?? 0) > 0 && !previous.automaticHyphen &&
                 previous.postBreakWidthSP == nil && previous.hasStableInternalEdges))
    }

    // A link target can contribute one empty, forbidden penalty
    // before the first box. It has neither width nor a margin edge.
    package static func hasInitialMarginPenalty(_ items: [LineSegment]) -> Bool {
        guard items.count > 1, let item = items.first, item.discardableAtLineStart,
              item.penalty >= 10_000, item.widthSP == 0, item.hyphenWidthSP == nil,
              item.leading == TeXGlue(), item.additionalLeading.isEmpty,
              item.internalGlue == LineElasticity(), item.hasFixedMarginEdges else { return false }
        let next = items[1]
        return !next.discardableAtLineStart && next.leading == TeXGlue() && next.additionalLeading.isEmpty
    }

    // A penalty attached to a word leaves its glyph edges intact. In
    // \nobreak\hfil\break the forced break occupies a separate segment.
    // The preceding penalty prevents it from ever starting a line and
    // the nonzero fill stops the search for a protruding right glyph.
    package static func permitsMarginBreaks(_ items: [LineSegment], allowManual: Bool = false) -> Bool {
        // A run-in heading can end with a fixed skip, two empty
        // no-break penalties and the fill of a forced newline (~\\).
        // A break before the skip discards this entire sequence. On the
        // same line the fill still shields the rightmost glyph.
        func hasFixedSkipBeforeNewline(at i: Int) -> Bool {
            guard i > 0, i + 3 < items.count,
                  items[i - 1].penalty == 0, items[i - 1].hyphenWidthSP == nil,
                  !items[i - 1].discardableAtLineStart, items[i - 1].widthSP > 0,
                  items[i + 2].penalty <= -10_000, items[i + 2].discardableAtLineStart,
                  items[i + 2].hasFixedMarginEdges, items[i + 2].internalGlue == LineElasticity(),
                  !items[i + 3].discardableAtLineStart, items[i + 3].widthSP > 0 else { return false }
            for item in items[i...(i + 1)] {
                guard item.penalty == 10_000, item.discardableAtLineStart,
                      item.widthSP == 0, item.hyphenWidthSP == nil, item.hasFixedMarginEdges,
                      item.leading == TeXGlue(), item.internalGlue == LineElasticity() else { return false }
            }
            // A zero kern directly before the skip can supply the
            // breakpoint. It adds no width or elasticity (e.g. after
            // a typewriter group at the end of the heading).
            let gaps = items[i].additionalLeading
            guard items[i + 1].additionalLeading.isEmpty,
                  gaps.count == 1 || (gaps.count == 2 && gaps[0] == TeXGlue()),
                  let skip = gaps.last else { return false }
            return skip.widthSP > 0 && skip.stretch == TeXGluePart() && skip.shrink == TeXGluePart()
        }

        // A vertical adjustment stays on the line after its interword
        // space. The following no-break penalty is empty, and only the
        // forced newline contributes fill. After a forced newline, ~\\
        // has the same pair of penalties. A space after an optional line
        // gap is discarded too. Neither case permits a break inside.
        func hasPenaltyPairBeforeNewline(at i: Int) -> Bool {
            guard i > 0, i + 3 < items.count, items[i + 1].discardableAtLineStart,
                  items[i + 1].leading == TeXGlue() else { return false }
            if items[i].discardableAtLineStart {
                guard items[i - 1].penalty <= -10_000, items[i - 1].discardableAtLineStart,
                      items[i + 2].penalty <= -10_000, items[i + 2].discardableAtLineStart,
                      items[i].leading == TeXGlue() || items[i].leading.widthSP > 0 else { return false }
            } else if items[i].leading.widthSP <= 0 {
                return false
            }
            for part in items[i...(i + 1)] {
                guard part.widthSP == 0, part.penalty == 10_000, part.hyphenWidthSP == nil,
                      part.additionalLeading.isEmpty, part.internalGlue == LineElasticity(),
                      part.hasFixedMarginEdges, part.discretionaryStart == nil,
                      part.postBreakWidthSP == nil, !part.automaticHyphen else { return false }
            }
            return true
        }

        // A horizontal float at the paragraph tail can follow two
        // identical spaces (for example, around a counter assignment).
        // At the last word break TeX drops the entire pair together with
        // the no-break penalty. Otherwise both spaces enter the line.
        func hasPairedSpacesBeforeFinalMarker(at index: Int) -> Bool {
            guard index > 0, index + 2 == items.count else { return false }
            let previous = items[index - 1], item = items[index], end = items[index + 1]
            return previous.penalty == 0 && previous.hyphenWidthSP == nil &&
                !previous.discardableAtLineStart && previous.widthSP > 0 &&
                item.penalty == 10_000 && item.widthSP == 0 && item.hyphenWidthSP == nil &&
                item.hasFixedMarginEdges && item.internalGlue == LineElasticity() &&
                item.leading.widthSP > 0 && item.leading.stretch.order == 0 && item.leading.shrink.order == 0 &&
                item.additionalLeading.count == 1 && item.additionalLeading.first == item.leading &&
                end.isOrdinaryWord && end.widthSP == 0 && end.leading == TeXGlue()
        }

        for (index, item) in items.enumerated() {
            guard item.penalty <= -10_000 else {
                if item.discardableAtLineStart {
                    if index == 0 && hasInitialMarginPenalty(items) { continue }
                    if hasFixedSkipBeforeNewline(at: index) || hasPenaltyPairBeforeNewline(at: index) ||
                        hasPairedSpacesBeforeFinalMarker(at: index) { continue }
                    if index > 0, index + 1 < items.count || (allowManual && (items[index - 1].hyphenWidthSP ?? 0) > 0),
                       item.isGlueAfterDiscretionary(items[index - 1], allowManual: allowManual) {
                        continue
                    }
                    // The following glue can itself precede a forbidden
                    // penalty. A break here drops both on the next line.
                    if index > 1, index + 1 < items.count, item.penalty >= 10_000,
                       item.widthSP == 0, item.hyphenWidthSP == nil, item.hasFixedMarginEdges,
                       items[index - 1].isGlueAfterDiscretionary(items[index - 2], allowManual: allowManual) {
                        continue
                    }
                    // A forbidden penalty after an interword space can
                    // follow a chosen break. The penalty and any following
                    // space disappear together at the start of that line.
                    guard index > 0, index + 1 < items.count, item.penalty >= 10_000,
                          item.widthSP == 0, item.additionalLeading.isEmpty,
                          item.hyphenWidthSP == nil, item.hasFixedMarginEdges else { return false }
                    let previous = items[index - 1]
                    if item.leading == TeXGlue() {
                        guard previous.penalty >= 10_000 else { return false }
                    } else {
                        guard previous.penalty == 0, previous.hyphenWidthSP == nil,
                              !previous.discardableAtLineStart else { return false }
                    }
                }
                continue
            }
            if index + 2 < items.count, items[index + 1].isGlueAfterDiscretionary(item) { continue }
            // A forced manual hyphen, unlike a forced penalty followed
            // by discardable glue, has its own measured pre-break list.
            if allowManual, index + 1 < items.count, !item.discardableAtLineStart, !item.automaticHyphen,
               (item.hyphenWidthSP ?? 0) > 0, item.postBreakWidthSP == nil { continue }
            guard index + 1 < items.count, item.hyphenWidthSP == nil else { return false }
            if !item.discardableAtLineStart { continue }
            guard index > 0, items[index - 1].penalty >= 10_000,
                  (!items[index - 1].discardableAtLineStart || hasFixedSkipBeforeNewline(at: index - 2) ||
                      hasPenaltyPairBeforeNewline(at: index - 2)),
                  item.widthSP == 0, item.leading == TeXGlue(),
                  item.additionalLeading.count == 1, let fill = item.additionalLeading.first,
                  fill.widthSP == 0, fill.stretch.order > 0, fill.stretch.amountSP > 0,
                  fill.shrink == TeXGluePart() else { return false }
        }
        return true
    }
}

/// Net changes in word width at the two limits, already weighted and
/// including any font kern contribution. Amounts are positive magnitudes.
package struct LineExpansionCapacity: Sendable {
    package let stretchSP: Int64
    package let shrinkSP: Int64

    package init(stretchSP: Int64, shrinkSP: Int64) {
        self.stretchSP = stretchSP
        self.shrinkSP = shrinkSP
    }
}

extension LineExpansionCapacity {
    static func residual(_ shortfall: Int64, capacity: Int64, steps: Int64,
                         left: LineMarginVariation? = nil, right: LineMarginVariation? = nil) -> Int64 {
        let capacity = capacity + (left?.change(for: shortfall) ?? 0) + (right?.change(for: shortfall) ?? 0)
        guard capacity > 0, steps > 0 else { return shortfall }
        let demand = abs(shortfall)
        // Only spare capacity incurs pdfTeX's half-step estimate.
        // A disabled direction has zero capacity and never divides by zero.
        let amount = demand < capacity ? capacity / steps / 2 : demand - capacity
        return shortfall > 0 ? amount : -amount
    }
}

private struct ExpansionScores {
    private let prefix: [LineExpansionCapacity]
    private let stretchSteps: Int64
    private let shrinkSteps: Int64

    init(_ items: [LineSegment], _ capacities: [LineExpansionCapacity],
         stretchSteps: Int64, shrinkSteps: Int64) throws {
        try CompilationDeadline.check()
        guard items.count == capacities.count, items.count <= 8192,
              (0...1000).contains(stretchSteps), (0...500).contains(shrinkSteps),
              stretchSteps > 0 || shrinkSteps > 0 else { throw ParagraphBreakError.inputOutsideProfile }
        self.stretchSteps = stretchSteps
        self.shrinkSteps = shrinkSteps
        // At most 8192 * max_dimen in either direction. Score a candidate
        // in constant time even when the two limits and their steps differ.
        var sums = [LineExpansionCapacity(stretchSP: 0, shrinkSP: 0)]
        sums.reserveCapacity(items.count + 1)
        for (item, limit) in zip(items, capacities) {
            try CompilationDeadline.check()
            // A rigid backspace, such as the offset before a hanging
            // label, contributes signed width but no expandable glyphs.
            let capacity = 0...max(0, item.widthSP)
            guard item.hasFixedMarginEdges, (-1_073_741_823...1_073_741_823).contains(item.widthSP),
                  capacity.contains(limit.stretchSP), capacity.contains(limit.shrinkSP),
                  stretchSteps > 0 || limit.stretchSP == 0, shrinkSteps > 0 || limit.shrinkSP == 0 else {
                throw ParagraphBreakError.inputOutsideProfile
            }
            let prev = sums.last!
            sums.append(.init(stretchSP: prev.stretchSP + limit.stretchSP, shrinkSP: prev.shrinkSP + limit.shrinkSP))
        }
        prefix = sums
    }

    func residual(_ shortfall: Int64, from start: Int, to end: Int,
                  left: LineMarginVariation?, right: LineMarginVariation?) -> Int64 {
        let stretching = shortfall > 0
        let capacity = stretching ? prefix[end].stretchSP - prefix[start].stretchSP
                                  : prefix[end].shrinkSP - prefix[start].shrinkSP
        return LineExpansionCapacity.residual(shortfall, capacity: capacity,
                                              steps: stretching ? stretchSteps : shrinkSteps,
                                              left: left, right: right)
    }
}

/// A ligature at either exposed edge can change the expansion allowance
/// used when scoring a line. Its signed credit is not a new packing kern.
package struct LineMarginVariation: Sendable {
    let amountSP: Int64
    let stretch: Bool
    let shrink: Bool

    package init(amountSP: Int64, stretch: Bool, shrink: Bool) {
        self.amountSP = amountSP
        self.stretch = stretch
        self.shrink = shrink
    }

    func change(for shortfall: Int64) -> Int64 {
        shortfall > 0 ? (stretch ? -amountSP : 0) : (shrink ? amountSP : 0)
    }
}

/// Signed protrusion credits for the exposed glyph at either end of an
/// ordinary segment. Credits affect candidate scores, not packed positions.
package struct LineScoringMargin: Sendable {
    package let leftSP: Int64
    package let rightSP: Int64

    package let leftVariation: LineMarginVariation?
    package let rightVariation: LineMarginVariation?

    package init(leftSP: Int64, rightSP: Int64, leftVariation: LineMarginVariation? = nil,
                 rightVariation: LineMarginVariation? = nil) {
        self.leftSP = leftSP
        self.rightSP = rightSP
        self.leftVariation = leftVariation
        self.rightVariation = rightVariation
    }

    var valid: Bool {
        let range: ClosedRange<Int64> = -1_073_741_823...1_073_741_823
        return range.contains(leftSP) && range.contains(rightSP) &&
            range.contains(leftVariation?.amountSP ?? 0) && range.contains(rightVariation?.amountSP ?? 0)
    }

    var neutral: Bool { leftSP == 0 && rightSP == 0 && leftVariation == nil && rightVariation == nil }
}

/// - Experimental: This declaration can change in a minor release.
public struct LineMeasure: Sendable, Equatable {
    public let indentSP: Int64
    public let widthSP: Int64
    public init(indentSP: Int64, widthSP: Int64) {
        self.indentSP = indentSP
        self.widthSP = widthSP
    }
}

/// - Experimental: This declaration can change in a minor release.
public struct LineBreakSettings: Sendable, Equatable {
    public var shape: [LineMeasure] = []
    // TeX continues numbering paragraph lines after a display. Only
    // layout within this package supplies an offset to the breaker.
    package var precedingLines = 0

    package func lineMeasure(at line: Int, width: Int64) -> LineMeasure {
        if !shape.isEmpty { return shape[min(line, shape.count - 1)] }
        let useHang = hangAfter >= 0 ? line >= hangAfter : line < -hangAfter
        if useHang && hangingIndentSP != 0 {
            return LineMeasure(indentSP: max(0, hangingIndentSP), widthSP: width - abs(hangingIndentSP))
        }
        return LineMeasure(indentSP: 0, widthSP: width)
    }

    public var hangingIndentSP: Int64 = 0
    public var hangAfter: Int64 = 1
    public var left = TeXGlue()
    public var right = TeXGlue()
    public var lastLineFill = TeXGlue(stretch: .init(amountSP: 65_536, order: 1))
    public var pretolerance: Int64 = 100
    public var tolerance: Int64 = 200
    public var looseness: Int64 = 0
    public var linePenalty: Int64 = 10
    public var adjacentDemerits: Int64 = 10_000
    public var doubleHyphenDemerits: Int64 = 10_000
    public var finalHyphenDemerits: Int64 = 5_000
    public var emergencyStretchSP: Int64 = 0
    public init() {}
}

/// Accumulates the movement of each glue node, rounding its cumulative
/// position. Rounding each space independently introduces a drift on long lines.
///
/// - Experimental: This declaration can change in a minor release.
public struct LineGlueAdjustment: Sendable {
    public let order: Int
    public let stretching: Bool
    private let ratio: GlueRatio
    private let valid: Bool
    private var total: Int64 = 0
    private var rounded: Int64 = 0

    public init(shortfallSP: Int64, elasticity: LineElasticity) {
        valid = elasticity.valid
        stretching = shortfallSP >= 0
        let dominant = elasticity.dominant(stretching: stretching)
        order = dominant.order
        ratio = GlueRatio(shortfallSP: shortfallSP, availableSP: dominant.available, limitShrink: order == 0)
    }

    package func widthInsideSpan(of glue: TeXGlue) throws -> Int64 {
        guard valid && glue.isTeXDimension else { throw ParagraphBreakError.inputOutsideProfile }
        let part = stretching ? glue.stretch : glue.shrink
        guard part.order == order else { return glue.widthSP }
        return glue.widthSP + ratio.roundedSpanMovement(for: part.amountSP)
    }

    public mutating func width(of glue: TeXGlue) throws -> Int64 {
        guard valid && glue.isTeXDimension else { throw ParagraphBreakError.inputOutsideProfile }
        let part = stretching ? glue.stretch : glue.shrink
        if part.order != order || part.amountSP == 0 { return glue.widthSP }
        let (accumulated, overflow) = total.addingReportingOverflow(part.amountSP)
        guard !overflow else { throw ParagraphBreakError.inputOutsideProfile }
        total = accumulated
        let new = ratio.roundedMovement(at: total)
        let result = glue.widthSP + new - rounded
        rounded = new
        return result
    }
}

/// - Experimental: This declaration can change in a minor release.
public struct BrokenLine: Sendable {
    public let end: Int
    public let measure: LineMeasure
    public let badness: Int64
    public let fitness: Int
    public let totalDemerits: Int64
    public var adjustment: LineGlueAdjustment
}

/// - Experimental: This declaration can change in a minor release.
public struct ParagraphBreaks: Sendable {
    public enum Pass: String, Sendable { case first, hyphenated, emergency }
    public let pass: Pass
    public let lines: [BrokenLine]
}

/// One feasible candidate from TeX's paragraph trace. An artificial break can
/// rescue the last active node on the last pass without adding line demerits.
///
/// - Experimental: This declaration can change in a minor release.
public struct LineBreakCandidate: Sendable {
    public let pass: ParagraphBreaks.Pass
    public let start: Int
    public let end: Int
    public let badness: Int64
    public let penalty: Int64
    public let lineDemerits: Int64
    public let artificial: Bool
}

/// - Experimental: This declaration can change in a minor release.
public enum ParagraphBreakError: Error, Equatable {
    case inputOutsideProfile
    case noFinalBreak
}

/// Constant-measure line breaking. All dimensions are integer scaled points.
///
/// - Experimental: This declaration can change in a minor release.
public enum TeXLineBreaker {
    public static func badness(_ shortfall: Int64, available: Int64) -> Int64 {
        if shortfall <= 0 { return 0 }
        if available <= 0 { return 10_000 }
        let r: Int64
        if shortfall <= 7_230_584 { r = shortfall * 297 / available }
        else if available >= 1_663_497 { r = shortfall / (available / 297) }
        else { return 10_000 }
        if r > 1290 { return 10_000 }
        return (r*r*r + 131_072) / 262_144
    }

    private struct Aggregate {
        var width: Int64 = 0
        var flex = LineElasticity()
    }

    private struct Node {
        let start: Int
        let lineCount: Int
        let previous: Int?
        let fitness: Int
        let badness: Int64
        let demerits: Int64
        let flagged: Bool
    }

    public static func breakLines(_ items: [LineSegment], measureSP: Int64,
                                  settings: LineBreakSettings = .init(),
                                  trace: ((LineBreakCandidate) -> Void)? = nil) throws -> ParagraphBreaks {
        guard let result = try solve(items, measureSP: measureSP, settings: settings, firstPassOnly: false, trace: trace) else {
            throw ParagraphBreakError.noFinalBreak
        }
        return result
    }

    /// Allows a caller to postpone constructing automatic discretionary nodes
    /// until a paragraph actually needs TeX's second pass.
    public static func firstPass(_ items: [LineSegment], measureSP: Int64,
                                 settings: LineBreakSettings = .init()) throws -> ParagraphBreaks? {
        try solve(items, measureSP: measureSP, settings: settings, firstPassOnly: true, trace: nil)
    }

    /// Score ordinary words with symmetric, four-step font expansion
    /// (pdfTeX 40/40/10). Each entry is the word's positive capacity in sp,
    /// net of font kerns, or zero for no expansion. The caller must still
    /// choose physical glyph rates and repack the winning lines separately.
    package static func firstPass(_ items: [LineSegment], measureSP: Int64,
                                  settings: LineBreakSettings = .init(),
                                  fourStepExpansionSP: [Int64]) throws -> ParagraphBreaks? {
        try CompilationDeadline.check()
        guard items.count == fourStepExpansionSP.count, items.count <= 8192,
              settings.shape.isEmpty, settings.hangingIndentSP == 0, settings.looseness == 0,
              settings.precedingLines == 0, settings.left == TeXGlue(), settings.right == TeXGlue(),
              settings.lastLineFill == LineBreakSettings().lastLineFill,
              items.isEmpty || items[0].leading == TeXGlue()
        else { throw ParagraphBreakError.inputOutsideProfile }
        for (item, limit) in zip(items, fourStepExpansionSP) {
            try CompilationDeadline.check()
            let gap = item.leading
            guard item.isOrdinaryWord, (1...1_073_741_823).contains(item.widthSP),
                  limit >= 0, limit <= item.widthSP, gap.stretch.order == 0, gap.shrink.order == 0,
                  gap.stretch.amountSP >= 0, gap.shrink.amountSP >= 0, gap.shrink.amountSP <= gap.widthSP
            else { throw ParagraphBreakError.inputOutsideProfile }
        }
        return try firstPass(items, measureSP: measureSP, settings: settings,
                             expansion: fourStepExpansionSP.map { LineExpansionCapacity(stretchSP: $0, shrinkSP: $0) },
                             stretchSteps: 4, shrinkSteps: 4)
    }

    /// Expansion changes the score, never the unadjusted geometry returned
    /// for the selected lines. The caller must repack each of those lines.
    /// Autoexpanded characters keep the same quad and margin codes.
    /// Ligature edges carry a separate substitution adjustment.
    package static func firstPass(_ items: [LineSegment], measureSP: Int64,
                                  settings: LineBreakSettings = .init(),
                                  expansion: [LineExpansionCapacity], stretchSteps: Int64, shrinkSteps: Int64,
                                  scoringMargins: [LineScoringMargin]? = nil) throws -> ParagraphBreaks? {
        let scores = try ExpansionScores(items, expansion, stretchSteps: stretchSteps, shrinkSteps: shrinkSteps)
        return try solve(items, measureSP: measureSP, settings: settings, firstPassOnly: true,
                         trace: nil, scoringMargins: scoringMargins, expansion: scores)
    }

    /// Only for segments whose score edges are known before
    /// breaking. The caller must pack the selected lines independently.
    package static func firstPass(_ items: [LineSegment], measureSP: Int64,
                                  settings: LineBreakSettings = .init(), scoringMargins: [LineScoringMargin],
                                  trace: ((LineBreakCandidate) -> Void)? = nil) throws -> ParagraphBreaks? {
        try solve(items, measureSP: measureSP, settings: settings, firstPassOnly: true,
                  trace: trace, scoringMargins: scoringMargins)
    }

    /// Explicit discretionary hyphens can be used before pattern matching.
    package static func firstPass(_ items: [LineSegment], measureSP: Int64, settings: LineBreakSettings,
                                  stretchSteps: Int64, shrinkSteps: Int64, manual: [Int: LineSpellingScore],
                                  score: (Range<Int>) throws -> LineSpellingScore) throws -> ParagraphBreaks? {
        guard settings.looseness == 0 else { throw ParagraphBreakError.inputOutsideProfile }
        let scores = try HyphenatedLineScores(items, stretchSteps: stretchSteps, shrinkSteps: shrinkSteps,
                                              manual: manual, score: score)
        return try solve(items, measureSP: measureSP, settings: settings, firstPassOnly: true,
                         trace: nil, spellings: scores)
    }

    /// A later pass with spelling-specific scores. Restrict the callback
    /// to preparation: the active-node search itself never shapes text.
    package static func laterPasses(_ items: [LineSegment], measureSP: Int64, settings: LineBreakSettings,
                                    stretchSteps: Int64, shrinkSteps: Int64,
                                    manual: [Int: LineSpellingScore] = [:],
                                    score: (Range<Int>) throws -> LineSpellingScore) throws -> ParagraphBreaks {
        guard settings.looseness == 0 else { throw ParagraphBreakError.inputOutsideProfile }
        let scores = try HyphenatedLineScores(items, stretchSteps: stretchSteps, shrinkSteps: shrinkSteps,
                                              manual: manual, score: score)
        var later = settings
        later.pretolerance = -1
        guard let result = try solve(items, measureSP: measureSP, settings: later, firstPassOnly: false,
                                     trace: nil, spellings: scores) else {
            throw ParagraphBreakError.noFinalBreak
        }
        return result
    }

    /// Unchanged segments, or a pass that does not use adjustment scores.
    package static func laterPasses(_ items: [LineSegment], measureSP: Int64, settings: LineBreakSettings,
                                    expansion: [LineExpansionCapacity]?, stretchSteps: Int64, shrinkSteps: Int64,
                                    scoringMargins: [LineScoringMargin]?) throws -> ParagraphBreaks {
        var later = settings
        later.pretolerance = -1
        let scores = try expansion.map { try ExpansionScores(items, $0, stretchSteps: stretchSteps, shrinkSteps: shrinkSteps) }
        guard let result = try solve(items, measureSP: measureSP, settings: later, firstPassOnly: false,
                                     trace: nil, scoringMargins: scoringMargins, expansion: scores) else {
            throw ParagraphBreakError.noFinalBreak
        }
        return result
    }

    private static func solve(_ items: [LineSegment], measureSP: Int64, settings: LineBreakSettings,
                              firstPassOnly: Bool, trace: ((LineBreakCandidate) -> Void)?,
                              scoringMargins: [LineScoringMargin]? = nil,
                              expansion: ExpansionScores? = nil,
                              spellings: HyphenatedLineScores? = nil) throws -> ParagraphBreaks? {
        try CompilationDeadline.check()
        if let margins = scoringMargins, items.count != margins.count {
            throw ParagraphBreakError.inputOutsideProfile
        }
        guard !items.isEmpty else { return ParagraphBreaks(pass: .first, lines: []) }
        // Interword glue is already removed from the start of a chosen
        // line by the prefix calculation below. The first word cannot
        // carry such material when the caller supplies fixed edges.
        if (scoringMargins != nil || expansion != nil) &&
            (!items[0].additionalLeading.isEmpty || !LineSegment.permitsMarginBreaks(items)) {
            throw ParagraphBreakError.inputOutsideProfile
        }
        guard items.count <= 8192, (1...1_073_741_823).contains(measureSP) else { throw ParagraphBreakError.inputOutsideProfile }
        let dimensions: ClosedRange<Int64> = -1_073_741_823...1_073_741_823
        let integers: ClosedRange<Int64> = -2_147_483_647...2_147_483_647
        guard settings.left.isTeXDimension, settings.right.isTeXDimension, settings.lastLineFill.isTeXDimension,
              dimensions.contains(settings.emergencyStretchSP), dimensions.contains(settings.hangingIndentSP),
              integers.contains(settings.hangAfter), settings.shape.count <= 8192,
              settings.shape.allSatisfy({ dimensions.contains($0.indentSP) && dimensions.contains($0.widthSP) }),
              [settings.pretolerance, settings.tolerance, settings.looseness, settings.linePenalty,
               settings.adjacentDemerits, settings.doubleHyphenDemerits, settings.finalHyphenDemerits].allSatisfy(integers.contains)
        else { throw ParagraphBreakError.inputOutsideProfile }
        if let margins = scoringMargins {
            guard settings.looseness == 0, items[0].leading == TeXGlue() else { throw ParagraphBreakError.inputOutsideProfile }
            for (item, margin) in zip(items, margins) {
                try CompilationDeadline.check()
                guard margin.valid, !item.discardableAtLineStart || margin.neutral,
                      item.hasFixedMarginEdges else {
                    throw ParagraphBreakError.inputOutsideProfile
                }
            }
        }
        // During scoring the final glue hides the right glyph unless it is
        // canonical zero glue. Zero coefficients are canonical regardless of
        // the source's glue-order spelling, e.g. 0pt plus 0fil. Packing sees
        // a different right edge; its calculation cannot reuse this value.
        let fill = settings.lastLineFill
        let scoresTerminalRight = fill.widthSP == 0 && fill.stretch.amountSP == 0 && fill.shrink.amountSP == 0
        var prefix = [Aggregate()]
        var extraLeading: [Int: Aggregate] = [:]
        for (index, item) in items.enumerated() {
            try CompilationDeadline.check()
            guard dimensions.contains(item.widthSP), dimensions.contains(item.hyphenWidthSP ?? 0), dimensions.contains(item.postBreakWidthSP ?? 0),
                  integers.contains(item.penalty), item.leading.isTeXDimension, item.additionalLeading.count <= 8192,
                  item.additionalLeading.allSatisfy(\.isTeXDimension), item.internalGlue.valid,
                  item.internalGlue.fitsSegment else { throw ParagraphBreakError.inputOutsideProfile }
            if let start = item.discretionaryStart {
                guard dimensions.contains(start.suffixCorrectionSP), start.interiorCorrectionsSP.count <= 63,
                      start.interiorCorrectionsSP.allSatisfy(dimensions.contains) else { throw ParagraphBreakError.inputOutsideProfile }
            }
            var entry = prefix.last!
            entry.width += item.widthSP + item.leading.widthSP
            entry.flex = entry.flex + item.internalGlue
            entry.flex.addValidated(item.leading)
            if !item.additionalLeading.isEmpty {
                guard item.additionalLeading.count <= 8192 else { throw ParagraphBreakError.inputOutsideProfile }
                var extra = Aggregate()
                for glue in item.additionalLeading {
                    guard glue.isTeXDimension else { throw ParagraphBreakError.inputOutsideProfile }
                    extra.width += glue.widthSP
                    extra.flex.add(glue)
                }
                guard extra.flex.fitsSegment, dimensions.contains(extra.width) else { throw ParagraphBreakError.inputOutsideProfile }
                extraLeading[index] = extra
                entry.width += extra.width
                entry.flex = entry.flex + extra.flex
            }
            prefix.append(entry)
        }
        // A sequence of penalties can leave more than one discardable segment
        // at the beginning of a line. Index the next box once for all candidates.
        let firstEdge = LineSegment.hasInitialMarginPenalty(items) ? 1 : 0
        var nextNonDiscardable = [Int]()
        if items.contains(where: \.discardableAtLineStart) {
            nextNonDiscardable = [Int](repeating: items.count, count: items.count + 1)
            for i in items.indices.reversed() {
                nextNonDiscardable[i] = items[i].discardableAtLineStart ? nextNonDiscardable[i + 1] : i
            }
        }
        var background = LineElasticity()
        background.add(settings.left)
        background.add(settings.right)
        // The final explicit shape repeats. For a hanging paragraph the two
        // regimes meet after abs(hangafter) lines. Once the remaining widths
        // are identical, only fitness needs to distinguish competing paths.
        let shapedLines = settings.shape.isEmpty
            ? (settings.hangingIndentSP == 0 ? 0 : Int(abs(settings.hangAfter)))
            : settings.shape.count-1
        let unequalLines = max(0, shapedLines - settings.precedingLines)
        // In TeX §835 the best candidates from easy_line itself survive the
        // transition to subsequent lines. lineCount is zero-based here.
        let finalDemeritGroup = max(0, unequalLines - 1)
        func lineMeasure(_ line: Int) -> LineMeasure {
            // Even a discarded candidate can exceed Int.max on 32-bit
            // platforms. The last measure repeats past the end of the shape.
            let (index, overflow) = line.addingReportingOverflow(settings.precedingLines)
            return settings.lineMeasure(at: overflow ? Int.max : index, width: measureSP)
        }
        func geometry(_ start: Int, _ end: Int, _ line: Int) -> (shortfall: Int64, flex: LineElasticity) {
            let post = start > 0 ? items[start - 1].postBreakWidthSP : nil
            // TeX subtracts the entire discardable prefix when it makes an
            // active node. A second penalty inside that prefix can see a
            // negative *future* glue total (including cancellation of fil).
            let first = start == 0 || post != nil || nextNonDiscardable.isEmpty ? start : nextNonDiscardable[start]
            var flex = prefix[end].flex - prefix[first].flex + background
            var width = prefix[end].width - prefix[first].width + settings.left.widthSP + settings.right.widthSP
            if let post { width += post }
            if first < items.count && post == nil {
                var leadingFlex = LineElasticity()
                leadingFlex.add(items[first].leading)
                flex = flex - leadingFlex
                width -= items[first].leading.widthSP
                if !items[first].additionalLeading.isEmpty, let extra = extraLeading[first] {
                    flex = flex - extra.flex
                    width -= extra.width
                }
                if end > first { width += items[first].discretionaryStart?.correction(afterSegments: end-first) ?? 0 }
            }
            if first == items.count {
                // Discarding to the end removes the terminal fill too. At
                // an earlier penalty we have subtracted it in advance, but
                // the running paragraph total has not yet reached that glue.
                if end < items.count {
                    var fillFlex = LineElasticity()
                    fillFlex.addValidated(settings.lastLineFill)
                    flex = flex - fillFlex
                    width -= settings.lastLineFill.widthSP
                }
            } else if end == items.count {
                width += settings.lastLineFill.widthSP
                flex.addValidated(settings.lastLineFill)
            }
            if end < items.count { width += items[end-1].hyphenWidthSP ?? 0 }
            return (lineMeasure(line).widthSP - width, flex)
        }
        func run(_ pass: ParagraphBreaks.Pass, threshold: Int64, lastPass: Bool) throws -> ParagraphBreaks? {
            var nodes = [Node(start: 0, lineCount: 0, previous: nil, fitness: 2, badness: 0, demerits: 0, flagged: false)]
            var active = [0]
            // Each pass owns two active lists. The next breakpoint can fill
            // the previous list's storage after the current scan has ended.
            var survivors: [Int] = []
            var best = [Node?](repeating: nil, count: 4)
            for end in 1...items.count {
                if end % 32 == 1 { try CompilationDeadline.check() }
                let item = items[end-1]
                let final = end == items.count
                if !final && (item.penalty >= 10_000 || (pass == .first && item.automaticHyphen)) { continue }
                let p = final ? -10_000 : max(-10_000, item.penalty)
                let flagged = final || item.hyphenWidthSP != nil
                let glueAfterDisc = item.discardableAtLineStart && end > 1 &&
                    item.isGlueAfterDiscretionary(items[end - 2], allowManual: spellings?.hasManualHyphen(at: end - 2) == true)
                // A pre-break list makes the discretionary itself stop the
                // search for the right margin, even without replacement ink.
                let visibleEnd = glueAfterDisc && items[end - 2].hyphenWidthSP == 0 ? end - 1 : end
                survivors.removeAll(keepingCapacity: true)
                for slot in best.indices { best[slot] = nil }
                var minimum = Int64.max
                func appendBest() {
                    for case let node? in best where node.demerits - minimum <= abs(settings.adjacentDemerits) {
                        survivors.append(nodes.count)
                        nodes.append(node)
                    }
                }
                var groupLine = -1
                for (offset, index) in active.enumerated() {
                    if offset % 1024 == 1023 { try CompilationDeadline.check() }
                    let prev = nodes[index]
                    let group = settings.looseness == 0 ? min(finalDemeritGroup, prev.lineCount) : prev.lineCount
                    if (settings.looseness != 0 || unequalLines > 0) && groupLine != group {
                        appendBest()
                        for slot in best.indices { best[slot] = nil }
                        minimum = Int64.max
                        groupLine = group
                    }
                    let g = geometry(prev.start, end, prev.lineCount)
                    var scoredShortfall = g.shortfall
                    let first = prev.start == 0 ? firstEdge :
                        (nextNonDiscardable.isEmpty ? prev.start : nextNonDiscardable[prev.start])
                    // A candidate starting at the first break and ending
                    // at the second contains neither ink nor expansion.
                    let betweenNewlines = p <= -10_000 && item.discardableAtLineStart && prev.start > 0 &&
                        items[prev.start - 1].penalty <= -10_000
                    if first < visibleEnd || !(glueAfterDisc || betweenNewlines) {
                        if let margins = scoringMargins {
                            guard first < visibleEnd else { throw ParagraphBreakError.inputOutsideProfile }
                            scoredShortfall += margins[first].leftSP
                            if !final || scoresTerminalRight { scoredShortfall += margins[visibleEnd - 1].rightSP }
                        }
                        if let expansion, scoredShortfall != 0 {
                            guard first < visibleEnd else { throw ParagraphBreakError.inputOutsideProfile }
                            scoredShortfall = expansion.residual(scoredShortfall, from: first, to: visibleEnd,
                                left: scoringMargins?[first].leftVariation,
                                right: !final || scoresTerminalRight ? scoringMargins?[visibleEnd - 1].rightVariation : nil)
                        }
                        if let spellings {
                            guard first < visibleEnd else { throw ParagraphBreakError.inputOutsideProfile }
                            scoredShortfall = spellings.residual(scoredShortfall, from: first, to: visibleEnd,
                                                                 includeRight: !final || scoresTerminalRight)
                        }
                    }
                    let stretching = scoredShortfall >= 0
                    let elasticity = g.flex.dominant(stretching: stretching)
                    let available = elasticity.available + (pass == .emergency && stretching && elasticity.order == 0 ? settings.emergencyStretchSP : 0)
                    let b: Int64
                    if !stretching && elasticity.order == 0 && -scoredShortfall > available { b = 10_001 }
                    else if elasticity.order > 0 { b = 0 }
                    else { b = badness(abs(scoredShortfall), available: available) }
                    let fit = stretching ? (b > 99 ? 0 : b > 12 ? 1 : 2) : (b > 12 ? 3 : 2)
                    let deactivate = b > 10_000 || p == -10_000
                    if !deactivate { survivors.append(index) }
                    let artificial = lastPass && deactivate && survivors.isEmpty && offset == active.count-1 && minimum == Int64.max
                    guard b <= threshold || artificial else { continue }
                    var cost: Int64 = 0
                    if !artificial {
                        let d = settings.linePenalty + b
                        cost = abs(d) >= 10_000 ? 100_000_000 : d*d
                        if abs(p) < 10_000 { cost += p * abs(p) }
                        if flagged && prev.flagged { cost += final ? settings.finalHyphenDemerits : settings.doubleHyphenDemerits }
                        if abs(fit - prev.fitness) > 1 { cost += settings.adjacentDemerits }
                    }
                    trace?(LineBreakCandidate(pass: pass, start: prev.start, end: end, badness: b,
                                              penalty: p, lineDemerits: cost, artificial: artificial))
                    cost += prev.demerits
                    if best[fit] == nil || cost <= best[fit]!.demerits {
                        best[fit] = Node(start: end, lineCount: prev.lineCount+1, previous: index, fitness: fit, badness: b, demerits: cost, flagged: flagged)
                        minimum = min(minimum, cost)
                    }
                }
                appendBest()
                if settings.looseness != 0 || unequalLines > 0 {
                    survivors.sort { nodes[$0].lineCount < nodes[$1].lineCount }
                    guard nodes.count <= 200_000 else { throw ParagraphBreakError.inputOutsideProfile }
                }
                swap(&active, &survivors)
                if active.isEmpty { return nil }
            }
            guard var winner = active.min(by: { nodes[$0].demerits < nodes[$1].demerits }) else { return nil }
            if settings.looseness != 0 {
                let baseline = nodes[winner].lineCount
                var selected: Int64 = 0
                for index in active {
                    let difference = Int64(nodes[index].lineCount - baseline)
                    if (difference > selected && difference <= settings.looseness)
                        || (difference < selected && difference >= settings.looseness)
                        || (difference == selected && nodes[index].demerits < nodes[winner].demerits) {
                        selected = difference
                        winner = index
                    }
                }
                if selected != settings.looseness && !lastPass { return nil }
            }
            var lines: [BrokenLine] = []
            while let previous = nodes[winner].previous {
                let node = nodes[winner]
                // No scoring credits in the provisional glue adjustment.
                // Winners with protrusion or expansion are packed by the caller.
                let g = geometry(nodes[previous].start, node.start, nodes[previous].lineCount)
                lines.append(BrokenLine(end: node.start, measure: lineMeasure(nodes[previous].lineCount), badness: node.badness, fitness: node.fitness,
                                        totalDemerits: node.demerits, adjustment: .init(shortfallSP: g.shortfall, elasticity: g.flex)))
                winner = previous
            }
            return ParagraphBreaks(pass: pass, lines: lines.reversed())
        }
        if settings.pretolerance >= 0, let result = try run(.first, threshold: min(10_000, settings.pretolerance), lastPass: false) { return result }
        if firstPassOnly { return nil }
        let emergency = settings.emergencyStretchSP > 0
        if let result = try run(.hyphenated, threshold: min(10_000, settings.tolerance), lastPass: !emergency) { return result }
        if emergency, let result = try run(.emergency, threshold: min(10_000, settings.tolerance), lastPass: true) { return result }
        throw ParagraphBreakError.noFinalBreak
    }
}
