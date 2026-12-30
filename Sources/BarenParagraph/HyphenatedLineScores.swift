/// Protrusion and expansion for one physical spelling. The same
/// spelling can be a complete word, a prefix ending in a hyphen,
/// a suffix or a slice between two successive line breaks.
package struct LineSpellingScore: Sendable {
    let margin: LineScoringMargin
    let stretch: Int64
    let shrink: Int64

    package init(margins: LineScoringMargin?, capacity: LineExpansionCapacity?) {
        margin = margins ?? LineScoringMargin(leftSP: 0, rightSP: 0)
        stretch = capacity?.stretchSP ?? 0
        shrink = capacity?.shrinkSP ?? 0
    }

    func valid(stretchSteps: Int64, shrinkSteps: Int64) -> Bool {
        margin.valid && (0...1_073_741_823).contains(stretch) && (0...1_073_741_823).contains(shrink)
            && (stretchSteps > 0 || stretch == 0) && (shrinkSteps > 0 || shrink == 0)
    }
}

/// Pattern hyphenation changes both the number of pieces and the
/// physical characters at the endpoints. Cache the alternatives within
/// each word, then score any candidate in constant time. Each row starts
/// at one possible segment and ends with the whole remaining suffix.
struct HyphenatedLineScores {
    private let rows: [[LineSpellingScore]]
    private let starts: [Int]
    private let prefix: [LineExpansionCapacity]
    // An explicit hyphen does not reshape either neighbouring fragment.
    // Keep its pre-break score separate from the unbroken prefix sum.
    private let manual: [Int: LineSpellingScore]
    private let stretchSteps: Int64
    private let shrinkSteps: Int64

    init(_ items: [LineSegment], stretchSteps: Int64, shrinkSteps: Int64,
         manual: [Int: LineSpellingScore] = [:],
         score: (Range<Int>) throws -> LineSpellingScore) throws {
        guard !items.isEmpty, items.count <= 8192, items.first?.leading == TeXGlue(),
              items.first?.additionalLeading.isEmpty == true,
              LineSegment.permitsMarginBreaks(items, allowManual: !manual.isEmpty),
              (0...1000).contains(stretchSteps), (0...500).contains(shrinkSteps) else {
            throw ParagraphBreakError.inputOutsideProfile
        }
        self.stretchSteps = stretchSteps
        self.shrinkSteps = shrinkSteps
        self.manual = manual
        for (index, value) in manual {
            guard items.indices.contains(index), index + 1 < items.count,
                  !items[index].automaticHyphen, !items[index].discardableAtLineStart,
                  (items[index].hyphenWidthSP ?? 0) > 0,
                  value.valid(stretchSteps: stretchSteps, shrinkSteps: shrinkSteps) else {
                throw ParagraphBreakError.inputOutsideProfile
            }
        }
        var rows: [[LineSpellingScore]] = []
        var starts: [Int] = []
        var prefix = [LineExpansionCapacity(stretchSP: 0, shrinkSP: 0)]
        var first = 0
        for (index, item) in items.enumerated() {
            guard item.postBreakWidthSP == nil, item.hasStableInternalEdges,
                  item.automaticHyphen ? item.hyphenWidthSP != nil :
                      ((item.hyphenWidthSP ?? 0) == 0 || (first == index && manual[index] != nil)),
                  index > first || item.discretionaryStart == nil,
                  index == first || (item.leading == TeXGlue() && item.additionalLeading.isEmpty),
                  index - first <= 63 else { throw ParagraphBreakError.inputOutsideProfile }
            if item.automaticHyphen { continue }
            for start in first...index {
                var row: [LineSpellingScore] = []
                for last in start...index {
                    try CompilationDeadline.check()
                    let value = try score(start..<(last + 1))
                    guard value.valid(stretchSteps: stretchSteps, shrinkSteps: shrinkSteps),
                          !items[start].discardableAtLineStart || value.margin.neutral else {
                        throw ParagraphBreakError.inputOutsideProfile
                    }
                    row.append(value)
                }
                rows.append(row)
                starts.append(first)
                let previous = prefix.last!
                if start == index {
                    let word = rows[first].last!
                    prefix.append(.init(stretchSP: previous.stretchSP + word.stretch,
                                        shrinkSP: previous.shrinkSP + word.shrink))
                } else {
                    prefix.append(previous)
                }
            }
            first = index + 1
        }
        guard first == items.count else { throw ParagraphBreakError.inputOutsideProfile }
        self.rows = rows
        self.starts = starts
        self.prefix = prefix
    }

    func hasManualHyphen(at index: Int) -> Bool { manual[index] != nil }

    func residual(_ shortfall: Int64, from start: Int, to end: Int, includeRight: Bool) -> Int64 {
        let first = rows[start]
        let lastStart = starts[end - 1]
        let left, right: LineScoringMargin
        let stretch, shrink: Int64
        if lastStart <= start {
            let part = manual[end - 1] ?? first[end - start - 1]
            left = part.margin
            right = part.margin
            stretch = part.stretch
            shrink = part.shrink
        } else {
            let suffix = first.last!
            let head = manual[end - 1] ?? rows[lastStart][end - lastStart - 1]
            let middle = start + first.count
            left = suffix.margin
            right = head.margin
            stretch = suffix.stretch + prefix[lastStart].stretchSP - prefix[middle].stretchSP + head.stretch
            shrink = suffix.shrink + prefix[lastStart].shrinkSP - prefix[middle].shrinkSP + head.shrink
        }
        let demand = shortfall + left.leftSP + (includeRight ? right.rightSP : 0)
        guard demand != 0 else { return 0 }
        return LineExpansionCapacity.residual(demand, capacity: demand > 0 ? stretch : shrink,
                                              steps: demand > 0 ? stretchSteps : shrinkSteps,
                                              left: left.leftVariation, right: includeRight ? right.rightVariation : nil)
    }
}
