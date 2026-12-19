import BarenParagraph

/// The breaker's indices refer to its temporary discretionary pieces. Only
/// the ends returned after materialization can index the words being painted.
struct ParagraphLinePlan: RandomAccessCollection {
    struct Line {
        let range: Range<Int>
        let measure: LineMeasure?
        let adjustment: LineGlueAdjustment?
        let margins: RomanMarginPacking?
    }

    fileprivate let ends: [Int]
    fileprivate let adjusted: ParagraphBreaks?
    fileprivate let margins: [RomanMarginPacking]?
    let hasUnretainedDiscretionaries: Bool
    var pass: ParagraphBreaks.Pass? { adjusted?.pass }

    var startIndex: Int { ends.startIndex }
    var endIndex: Int { ends.endIndex }

    subscript(index: Int) -> Line {
        let start = index == 0 ? 0 : ends[index - 1]
        let selected = adjusted?.lines[index]
        return Line(range: start..<ends[index], measure: selected?.measure,
                    adjustment: selected?.adjustment, margins: margins?[index])
    }

    func finalBadness(for words: [ParagraphWord], settings: LineBreakSettings, defaultWidth: Int64) throws -> Int64 {
        guard let line = last else { throw BarenError("Missing final paragraph line") }
        if let packed = line.margins {
            return try packed.elasticity.packingBadness(shortfallSP: packed.shortfall, hasNodes: true)
        }
        let contents = ParagraphLineContents(words, in: line.range)
        return try contents.finalPackingBadness(width: line.measure?.widthSP ?? defaultWidth, settings: settings)
    }
}

/// Select a pass without consulting the current page. The caller handles
/// Japanese spacing and checks whether the outer layout permits protrusion.
struct ParagraphLinePlanner {
    let breaker: ParagraphLineBreaker
    let parameters: ParagraphParameters
    let hyphenator: ParagraphHyphenator
    let textFaces: LayoutTextMetrics
    let measure: Int64
    let precedingLines: Int

    struct Protrusion {
        let codes: [FontProtrusionCode: Int64]
        let firstLaTeXCaseConversionForTimes: EngineDiagnostic?
        let observeActiveTimesProtrusionEdge: ((Int64, SourcePoint) throws -> Void)?
    }

    func plan(_ words: inout [ParagraphWord], japanese: Bool, capturing: Bool,
              protrusion: Protrusion? = nil, expansionTable: FontExpansionTable? = nil) throws -> ParagraphLinePlan {
        let adjusted: ParagraphBreaks?
        let margins: [RomanMarginPacking]?
        let expansion = try expansionTable.flatMap { table -> ParagraphFontExpansion? in
            guard parameters.expansionLevel > 0 else { return nil }
            guard !japanese, textFaces.profile == .computerModern else {
                throw BarenError("Font expansion requires stock roman text")
            }
            return try ParagraphFontExpansion(words, table: table, scoring: parameters.expansionLevel > 1)
        }
        if protrusion != nil || expansion != nil {
            let roman = RomanParagraphMargins(words: words, paragraphParameters: parameters,
                                              fontProtrusionCodes: protrusion?.codes ?? [:],
                                              firstLaTeXCaseConversionForTimes: protrusion?.firstLaTeXCaseConversionForTimes,
                                              observeActiveTimesProtrusionEdge: protrusion?.observeActiveTimesProtrusionEdge)
            let selection = try roman.arrange(using: breaker, measure: measure, precedingLines: precedingLines,
                                              expansion: expansion) { original in
                let split = try hyphenator.splitting(original, pass: .withPatterns, parameters: parameters, textFaces: textFaces)
                return split.count == original.count && !split.contains(where: \.isAutomaticHyphen)
            }
            adjusted = selection.breaks
            margins = try expansion?.apply(to: &words, lines: selection.breaks.lines,
                                           packing: selection.packing) ?? selection.packing
        } else {
            margins = nil
            if japanese || parameters.usesLineSettings || words.contains(where: {
                $0.endsWithMathPenalty || $0.discretionary != nil || !$0.additionalLeading.isEmpty
                    || $0.fragments.contains(where: \.hasElasticity)
            }) {
                adjusted = try chooseTeXBreaks(&words)
            } else {
                words = try hyphenator.splitting(words, pass: .exceptionsOnly, parameters: parameters, textFaces: textFaces)
                adjusted = nil
            }
        }
        let selected = try adjusted?.lines.map(\.end) ?? breaker.raggedBreaks(for: words, measure: measure)
        // Coalescing the spelling can discard information required by unhbox.
        // Record the boundary before changing any of the selected pieces.
        let losesNodes = capturing && words.contains {
            $0.discretionary != nil || $0.hyphenAtBreak != nil || $0.isAutomaticHyphen
        }
        let ends = try breaker.materialize(&words, at: selected, size: textFaces.active.size, fontProfile: textFaces.profile)
        guard ends.count == selected.count, (margins?.count ?? ends.count) == ends.count,
              (ends.last ?? 0) == words.count else {
            throw BarenError("Inconsistent paragraph lines after discretionary substitution")
        }
        return ParagraphLinePlan(ends: ends, adjusted: adjusted, margins: margins, hasUnretainedDiscretionaries: losesNodes)
    }

    private func chooseTeXBreaks(_ words: inout [ParagraphWord]) throws -> ParagraphBreaks {
        var settings = parameters.lineSettings
        settings.precedingLines = precedingLines
        let width = parameters.paragraphMeasureSP ?? measure
        if settings.pretolerance >= 0,
           let plain = try TeXLineBreaker.firstPass(breaker.segments(for: words), measureSP: width, settings: settings) {
            return plain
        }
        words = try hyphenator.splitting(words, pass: .withPatterns, parameters: parameters, textFaces: textFaces)
        settings.pretolerance = -1
        return try TeXLineBreaker.breakLines(breaker.segments(for: words), measureSP: width, settings: settings)
    }
}
