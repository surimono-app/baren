import BarenParagraph

/// Widths visible to pdfTeX's margin-kern conversions. They have the
/// opposite sign to protrusion. The right scan passes rightskip but
/// stops at nonzero parfillskip, even if the final glyph protrudes.
struct ParagraphMarginKerns: Sendable {
    let left: Int64
    let right: Int64

    init?(_ margins: RomanMarginPacking?, finalFill: TeXGlue) {
        guard let margins, margins.left != 0 || margins.right != 0 else { return nil }
        left = -margins.left
        right = finalFill == TeXGlue() ? -margins.right : 0
    }
}

private extension ParagraphWord {
    var isBareDiscretionary: Bool {
        discretionary?.before != nil && fragments.count == 1 &&
            fragments[0].breakPlaceholder == .penalty && width == 0
    }

    var isDiscretionaryGlueBreak: Bool {
        emptyDiscardableSegment && fragments.count == 1 && fragments[0].breakPlaceholder == .discretionaryGlue
    }

    var isManualHyphenGlueBreak: Bool {
        emptyDiscardableSegment && fragments.count == 1 && fragments[0].breakPlaceholder == .manualHyphenGlue
    }

    var hasMeasurableMarginLeading: Bool {
        // Kerns following glue are retained as rigid widths. They stay
        // between words, or disappear with the glue at a chosen break.
        guard hasUnretainedLeadingMaterial else { return true }
        // A zero kern immediately before glue can itself provide the
        // breakpoint. The original node is still needed for unskip.
        // sw@slant also inserts a measured italic correction immediately
        // before the restored interword glue. The two nodes share the same
        // break and are both discarded there. Do not infer this from the
        // width of an arbitrary user kern or a longer run of leading nodes.
        guard case .explicitKern(let kern)? = glueBreakOrigin,
              kern.explicitKern, additionalLeading.count >= 2,
              additionalLeading[0] == TeXGlue(widthSP: kern.width) else { return false }
        return kern.width == 0 || (kern.italicCorrectionKern && additionalLeading.count == 2)
    }
}

struct RomanMarginPacking {
    let left: Int64
    let right: Int64
    let shortfall: Int64
    let elasticity: LineElasticity
    var hasExpandedGlyphs = false

    var adjustment: LineGlueAdjustment { LineGlueAdjustment(shortfallSP: shortfall, elasticity: elasticity) }
}

/// A protruding glyph can affect the break score or only the final line
/// box. Keep those choices together so the same physical slots and codes
/// are used throughout the paragraph.
struct RomanParagraphMargins {
    let words: [ParagraphWord]
    let paragraphParameters: ParagraphParameters
    let fontProtrusionCodes: [FontProtrusionCode: Int64]
    let expandedFonts: [FontInstance: FontExpansion]
    let firstLaTeXCaseConversionForT1: EngineDiagnostic?
    let observeActiveT1ProtrusionEdge: ((FontInstance, SourcePoint) throws -> Void)?

    /// A nested title may consist entirely of vertical boxes. No glyph
    /// in those lists can become a protrusion edge of the parent line.
    static func onlyVerticalBoxes(_ words: [ParagraphWord]) throws -> Bool {
        var hasVerticalBox = false
        // A scaled tabular has horizontal boxes around its vertical
        // alignment. Inspect every sibling, without descending into
        // the cells or growing the call stack for nested wrappers.
        var roots = words.makeIterator()
        var pending: [ParagraphWord] = []
        while let word = pending.popLast() ?? roots.next() {
            try JobDeadline.check()
            guard word.discretionary == nil, word.hyphenAtBreak == nil, !word.isAutomaticHyphen,
                  !word.fragments.isEmpty else { return false }
            var index = 0
            while index < word.fragments.count {
                if let span = word.packedSpans[index] {
                    if span.isOpaqueVerticalBox(remaining: word.fragments.count - index) {
                        hasVerticalBox = true
                    } else if let raw = span.horizontalContents(remaining: word.fragments.count - index) {
                        if !raw.fragments.isEmpty { pending.append(raw) }
                    } else {
                        return false
                    }
                    index += span.count
                } else {
                    let fragment = word.fragments[index]
                    if isMigratingAdjustment(fragment) {
                        index += 1
                        continue
                    }
                    // A tabular can wrap the alignment in a single math
                    // vcenter. Only the scanner can prove it contains
                    // exactly that vertical box, independent of its ink.
                    if fragment.packedMathEdge == .verticalBox {
                        hasVerticalBox = true
                        index += 1
                        continue
                    }
                    guard fragment.text.isEmpty, fragment.encodedGlyph == nil, fragment.japanese == nil,
                          fragment.leader == nil, fragment.formula == nil, fragment.link == nil,
                          fragment.verticalRule == nil, fragment.verticalAdjustment == nil,
                          fragment.expandedGlyphs == nil else { return false }
                    if case .pgf(let special)? = fragment.mark {
                        guard special.isPageTransform, fragment.width == 0 else { return false }
                    } else {
                        // A trailing fill replaces the last of several
                        // skips. A zero-width fragment keeps the earlier
                        // glue in the line breaker without adding any ink.
                        let retainedGap = word.fragments.count == 1 && word.hasLeadingGap &&
                            !word.leadingEndsInKern && fragment.width == 0 && fragment.breakPlaceholder == nil &&
                            fragment.horizontalPenalty == nil && !fragment.isInlineMathBoundary
                        guard fragment.mark == nil, fragment.paragraphIndent || retainedGap ||
                              fragment.flexGlue != nil || fragment.explicitKern else { return false }
                    }
                    index += 1
                }
            }
        }
        return hasVerticalBox
    }

    private static func isMigratingAdjustment(_ fragment: Fragment) -> Bool {
        fragment.verticalAdjustment != nil && fragment.mark == nil && fragment.breakPlaceholder == nil &&
            fragment.expandedGlyphs == nil && fragment.isFixedParagraphSpacing
    }

    // A standalone figure does not supply any character to expand
    // or protrude. Keep the full normal line and placement calculation,
    // including centering glue and the graphic's transform markers.
    static func onlyArtwork(_ words: [ParagraphWord]) -> Bool {
        guard let word = words.first, word.discretionary == nil,
              word.hyphenAtBreak == nil, !word.isAutomaticHyphen else { return false }
        // Whitespace before \vspace may put the adjustment in a separate
        // word. Keep all breaks and migration nodes. These trailing nodes
        // have no expansible glyph or protruding edge of their own.
        for tail in words.dropFirst() {
            guard tail.discretionary == nil, tail.hyphenAtBreak == nil, !tail.isAutomaticHyphen,
                  tail.packedSpans.isEmpty, !tail.fragments.isEmpty else { return false }
            guard tail.fragments.allSatisfy(isMigratingAdjustment) else { return false }
        }
        var hasArtwork = false
        for f in word.fragments {
            guard f.text.isEmpty, f.encodedGlyph == nil, f.japanese == nil,
                  f.leader == nil, f.link == nil, f.expandedGlyphs == nil else { return false }
            if f.isRule { hasArtwork = true; continue }
            if f.formula != nil {
                guard f.isStandalonePDFImage else { return false }
                hasArtwork = true
            }
        }
        return hasArtwork
    }

    static var unsupportedMaterial: BarenError {
        BarenError("Margin protrusion requires ordinary roman paragraph material")
    }

    /// Break indices refer to the split spelling, if any. Packing must
    /// wait until the breaker has materialized the selected alternatives.
    func selectBreaks(using paragraphBreaker: ParagraphLineBreaker, measure defaultMeasure: Int64,
                      precedingLines: Int, expansion: ParagraphFontExpansion? = nil,
                      expansionTable: FontExpansionTable? = nil,
                      hyphenate: (([ParagraphWord]) throws -> [ParagraphWord])? = nil)
        throws -> (breaks: ParagraphBreaks, edges: [LineScoringMargin]?, firstEdge: Int, pieces: [ParagraphWord]?) {
        let settings = paragraphParameters.lineSettings
        guard paragraphParameters.protrusionLevel > 0 || expansion != nil,
              settings.looseness == 0,
              let first = words.first, !first.hasLeadingGap, first.additionalLeading.isEmpty,
              words.allSatisfy({ word in
                  // A pre-break hyphen can be scored independently of
                  // the spelling on an unbroken line. Validate it below.
                  word.discretionary?.after == nil && word.discretionary?.replacement == nil &&
                      word.discretionary?.appendsDisplacement != true &&
                      word.hyphenAtBreak == nil && word.verticalAdjustments.isEmpty &&
                      (!word.endsWithMathPenalty || word.fragments.last?.fixedInlineMath != nil) &&
                      word.hasMeasurableMarginLeading &&
                      (!word.isDiscardableAtLineStart || word.isDiscretionaryGlueBreak || word.isManualHyphenGlueBreak ||
                          (word.emptyDiscardableSegment && word.endsWithExplicitPenalty &&
                           word.fragments.count == 1 && word.fragments[0].breakPlaceholder == .penalty)) &&
                      !word.fragments.isEmpty &&
                      Self.supportsLineMaterial(word)
              }) else {
            if expansion != nil { throw BarenError("Font expansion requires ordinary paragraph material") }
            throw Self.unsupportedMaterial
        }
        var plain = settings
        plain.precedingLines = precedingLines
        let measure = paragraphParameters.paragraphMeasureSP ?? defaultMeasure
        let unsupported = BarenError(expansion == nil
            ? "Margin protrusion with additional hyphenation points is unsupported"
            : "Font expansion with additional hyphenation points is unsupported")
        let segments = try paragraphBreaker.segments(for: words)
        // Level one only adjusts packed lines. Check the same breakpoints
        // here even when no margin or expansion scores go to the breaker.
        guard LineSegment.permitsMarginBreaks(segments, allowManual: true) else { throw Self.unsupportedMaterial }
        let variationTable = paragraphParameters.expansionLevel > 1 && expansion != nil ? expansionTable : nil
        let firstEdge = LineSegment.hasInitialMarginPenalty(segments) ? 1 : 0
        let edges = try scoringEdges(variationTable, firstEdge: firstEdge)
        let scoring = paragraphParameters.expansionLevel > 1 ? expansion : nil
        func score(_ input: [ParagraphWord], _ range: Range<Int>,
                   adding hyphen: ParagraphWord? = nil) throws -> LineSpellingScore {
            var word = try paragraphBreaker.spelling(input[range])
            if let hyphen {
                word.fragments += hyphen.fragments
                word.width += hyphen.width
            }
            var margin = try edges == nil ? nil : margins(of: word, before: true, after: true,
                                                         skipInitialKerns: range.lowerBound == firstEdge,
                                                         variations: variationTable)
            // total_pw skips the first discretionary in the paragraph
            // and any following discardables. At a later line start a
            // nonempty pre-break list stops the scan. Physical packing
            // can see the actual hyphen after the lists are realized.
            if let current = margin, input[range.lowerBound].isBareDiscretionary {
                var left: LineScoringMargin?
                if range.lowerBound == 0,
                   let next = input.dropFirst().first(where: { !$0.isDiscardableAtLineStart }) {
                    left = try margins(of: next, before: true, after: false, variations: variationTable)
                }
                margin = LineScoringMargin(leftSP: left?.leftSP ?? 0, rightSP: current.rightSP,
                                           leftVariation: left?.leftVariation, rightVariation: current.rightVariation)
            }
            var capacity: LineExpansionCapacity?
            if scoring != nil, let table = expansionTable {
                let interrupted = try ParagraphFontExpansion.interruptedKerns(input, at: [range.upperBound],
                                                                              from: range.lowerBound)
                capacity = try ParagraphFontExpansion([word], table: table, scoring: true,
                                                      interruptedKerns: interrupted)?.capacities.first
            }
            return LineSpellingScore(margins: margin, capacity: capacity)
        }
        func manualScores(_ input: [ParagraphWord]) throws -> [Int: LineSpellingScore] {
            var scores: [Int: LineSpellingScore] = [:]
            for i in input.indices where input[i].discretionary?.before != nil {
                try JobDeadline.check()
                guard let part = try paragraphBreaker.discretionaryPart(input[i].discretionary?.before) else { continue }
                guard i + 1 < input.count, part.fragments.count == 1, part.packedSpans.isEmpty,
                      let hyphen = part.fragments.first, hyphen.text == "-", hyphen.width == part.width,
                      part.width > 0, Self.supportsLineMaterial(part),
                      let prefix = input[i].fragments.last,
                      input[i].isBareDiscretionary ||
                          (!prefix.text.isEmpty && prefix.font == hyphen.font && prefix.size == hyphen.size),
                      input[i + 1].fragments.first?.text.isEmpty == false ||
                          input[i + 1].isManualHyphenGlueBreak || input[i + 1].isBareDiscretionary,
                      !input[i + 1].hasLeadingGap, input[i + 1].additionalLeading.isEmpty else {
                    throw Self.unsupportedMaterial
                }
                scores[i] = try score(input, i..<(i + 1), adding: part)
            }
            return scores
        }
        let manual = try manualScores(words)
        let selected: ParagraphBreaks?
        if plain.pretolerance < 0 {
            selected = nil
        } else if !manual.isEmpty {
            selected = try TeXLineBreaker.firstPass(segments, measureSP: measure, settings: plain,
                stretchSteps: scoring?.stretchSteps ?? 0, shrinkSteps: scoring?.shrinkSteps ?? 0,
                manual: manual) { try score(words, $0) }
        } else if let expansion, paragraphParameters.expansionLevel > 1 {
            selected = try TeXLineBreaker.firstPass(segments, measureSP: measure, settings: plain,
                expansion: expansion.capacities, stretchSteps: expansion.stretchSteps,
                shrinkSteps: expansion.shrinkSteps, scoringMargins: edges)
        } else if let edges {
            selected = try TeXLineBreaker.firstPass(segments, measureSP: measure,
                                                    settings: plain, scoringMargins: edges)
        } else {
            selected = try TeXLineBreaker.firstPass(segments, measureSP: measure, settings: plain)
        }
        if let selected { return manual.isEmpty ? (selected, edges, firstEdge, nil) : (selected, nil, firstEdge, words) }
        // Defer pattern work until the first pass really fails. A new
        // discretionary invalidates both the word capacities and the edges.
        guard let split = try hyphenate?(words) else { throw unsupported }
        if !manual.isEmpty || split.count != words.count || split.contains(where: \.isAutomaticHyphen) {
            let pieces = try paragraphBreaker.segments(for: split)
            guard pieces.count == split.count, LineSegment.permitsMarginBreaks(pieces, allowManual: !manual.isEmpty) else {
                throw Self.unsupportedMaterial
            }
            let later: ParagraphBreaks
            if scoring == nil && edges == nil && manual.isEmpty {
                later = try TeXLineBreaker.laterPasses(pieces, measureSP: measure, settings: plain,
                    expansion: nil, stretchSteps: 0, shrinkSteps: 0, scoringMargins: nil)
            } else {
                guard scoring == nil || expansionTable != nil else { throw unsupported }
                later = try TeXLineBreaker.laterPasses(pieces, measureSP: measure, settings: plain,
                    stretchSteps: scoring?.stretchSteps ?? 0, shrinkSteps: scoring?.shrinkSteps ?? 0,
                    manual: try manualScores(split)) { try score(split, $0) }
            }
            return (later, nil, firstEdge, split)
        }
        let later = try TeXLineBreaker.laterPasses(segments, measureSP: measure, settings: plain,
            expansion: scoring?.capacities, stretchSteps: scoring?.stretchSteps ?? 0,
            shrinkSteps: scoring?.shrinkSteps ?? 0, scoringMargins: edges)
        return (later, edges, firstEdge, nil)
    }

    private var protruding: Bool {
        paragraphParameters.protrusionLevel > 0 && !fontProtrusionCodes.isEmpty
    }

    private func scoringEdges(_ table: FontExpansionTable?, firstEdge: Int) throws -> [LineScoringMargin]? {
        guard protruding && paragraphParameters.protrusionLevel > 1 else { return nil }
        // Resolve packed edges once, outside the break scoring loop.
        return try words.enumerated().map { index, word in
            try margins(of: word, before: true, after: true, skipInitialKerns: index == firstEdge, variations: table)
        }
    }

    private func margins(of word: ParagraphWord, before: Bool, after: Bool,
                         skipInitialKerns: Bool = false, variations: FontExpansionTable? = nil) throws -> LineScoringMargin {
        try JobDeadline.check()
        if word.fragments.count == 1, word.packedSpans.isEmpty {
            return try glyphMargins(of: word.fragments[0], before: before, after: after, variations: variations)
        }
        // pdfTeX's break score skips initial discardables. Final
        // packing keeps a nonzero kern at the start of the paragraph.
        var start = 0
        while skipInitialKerns, start + 1 < word.fragments.count,
              word.packedSpans[start] == nil, word.fragments[start].explicitKern {
            start += 1
        }
        let (first, last) = try Self.edgeCharacters(in: word, startingAt: start)
        let left = try before ? first.map { try glyphMargins(of: $0, before: true, after: false, variations: variations) } : nil
        let right = try after ? last.map { try glyphMargins(of: $0, before: false, after: true, variations: variations) } : nil
        return LineScoringMargin(leftSP: left?.leftSP ?? 0, rightSP: right?.rightSP ?? 0,
                                 leftVariation: left?.leftVariation, rightVariation: right?.rightVariation)
    }

    private func observeStockEdge(_ name: String, size: Int64, source: SourcePoint) throws {
        guard StockT1Metric.faces[name] != nil else { return }
        if let diagnostic = firstLaTeXCaseConversionForT1 { throw diagnostic }
        guard let observeActiveT1ProtrusionEdge else {
            throw EngineDiagnostic(point: source, reason: "Stock T1 margin protrusion requires its document metric observation")
        }
        try observeActiveT1ProtrusionEdge(FontInstance(name: name, size: size), source)
    }

    private func glyphMargins(of fragment: Fragment, before: Bool, after: Bool,
                              variations: FontExpansionTable?) throws -> LineScoringMargin {
        if fragment.isRule || fragment.isFixedParagraphSpacing { return LineScoringMargin(leftSP: 0, rightSP: 0) }
        if let box = fragment.packedMathEdge == .scriptGlyph ? fragment.formula?.box : fragment.fixedInlineMath {
            func amount(_ run: MathRun?, right: Bool) throws -> Int64 {
                guard let run, let name = run.texFont, let slot = run.texSlot else { throw Self.unsupportedMaterial }
                let key = FontProtrusionCode(name: name, size: run.sizeSP, slot: slot, right: right)
                // A fresh font may have been defined since the box was
                // captured, even when adjustment is disabled at par end.
                if run.packedText == .romanDigit, expandedFonts[FontInstance(name: name, size: run.sizeSP)] != nil {
                    throw Self.unsupportedMaterial
                }
                let code = fontProtrusionCodes[key, default: 0]
                let stockT1 = StockT1Metric.faces[name] != nil
                if stockT1, MathFont.localTextDescriptors[name] != nil || run.packedText == .psnfss {
                    // A zero code still exposes a T1 character to the
                    // same metric and case checks as ordinary text.
                    try observeStockEdge(name, size: run.sizeSP, source: fragment.source)
                }
                if code == 0 { return 0 }
                // A local \textfont0 can put the selected typewriter
                // face into a URL. Its T1 slot and quad still refer to
                // the document's original text TFM, not the paint font.
                let metrics: TeXFontMetrics
                if run.packedText == .psnfss, let face = PSNFSSPalatinoFace(rawValue: name) {
                    metrics = try face.metrics()
                } else if run.packedText == .psnfss, let face = PSNFSSCourierFace(rawValue: name) {
                    metrics = try face.metrics()
                } else if run.packedText == .psnfss, let face = PSNFSSTimesFace(rawValue: name) {
                    metrics = try face.metrics()
                } else if stockT1 {
                    guard MathFont.localTextDescriptors[name] != nil else { throw Self.unsupportedMaterial }
                    metrics = try MathFont.localText(FontInstance(name: name, size: run.sizeSP)).metrics
                } else {
                    metrics = try MathFont.declaredMetrics(named: name)
                }
                guard FontProtrusionCode.supports(name),
                      let quad = metrics.quad(at: run.sizeSP), quad >= 0 else {
                    throw Self.unsupportedMaterial
                }
                return FontProtrusionCode.amount(quad: quad, code: code)
            }
            let left = before && fragment.inlineMathEdges?.left != false
            let right = after && fragment.inlineMathEdges?.right != false
            return try LineScoringMargin(leftSP: left ? amount(box.runs.first, right: false) : 0,
                                         rightSP: right ? amount(box.runs.last, right: true) : 0)
        }
        let font = try StockTextFace.select(fragment.font, at: fragment.size)
        // The shaped slot belongs to the TeX font, even when it is virtual.
        // Cork ligatures and high bytes need not have the same glyph IDs in
        // the VF's paint font; those IDs never index the protrusion table.
        let shaped = try font.shape(fragment.text, at: fragment.size)
        guard FontProtrusionCode.supports(font.name), let quad = font.metrics.quad(at: fragment.size), quad >= 0,
              let first = shaped.glyphs.first?.slot, let last = shaped.glyphs.last?.slot else {
            throw EngineDiagnostic(point: fragment.source, reason: "Unsupported margin protrusion edge in font " +
                                   font.name + ": expected OT1 Computer Modern roman, italic, upright sans, or a supported stock T1 face")
        }
        try observeStockEdge(font.name, size: fragment.size, source: fragment.source)
        func amount(_ slot: UInt8, right: Bool) -> Int64 {
            let key = FontProtrusionCode(name: font.name, size: fragment.size, slot: slot, right: right)
            return FontProtrusionCode.amount(quad: quad, code: fontProtrusionCodes[key, default: 0])
        }
        // pdfTeX's cal_margin_kern_var uses the LEFT protrusion code
        // on both ends. For a ligature the original node and the
        // substituted character are distinct, even at the same size.
        func variation(_ glyph: StockTextGlyph?) -> LineMarginVariation? {
            guard let variations, let glyph, glyph.text.unicodeScalars.dropFirst().first != nil else { return nil }
            let credit = amount(glyph.slot, right: false)
            let instance = FontInstance(name: font.name, size: fragment.size)
            guard credit != 0, let spec = variations.fonts[instance] else { return nil }
            let weight = variations.codes[ExpansionCharacter(font: instance, slot: glyph.slot)] ?? 1000
            func changes(_ ratio: Int64) -> Bool {
                FontExpansionMeasurement.rate(ratio: ratio, weight: Int64(weight), font: spec) != 0
            }
            return LineMarginVariation(amountSP: credit, stretch: changes(1000), shrink: changes(-1000))
        }
        return LineScoringMargin(leftSP: before ? amount(first, right: false) : 0,
                                 rightSP: after ? amount(last, right: true) : 0,
                                 leftVariation: before ? variation(shaped.glyphs.first) : nil,
                                 rightVariation: after ? variation(shaped.glyphs.last) : nil)
    }

    func pack(_ lines: [BrokenLine], ends: [Int], edges: [LineScoringMargin]?,
              firstEdge: Int) throws -> [RomanMarginPacking] {
        guard lines.count == ends.count, ends.last == words.count, edges == nil || edges?.count == words.count else {
            throw BarenError("Inconsistent paragraph margin indices")
        }
        let settings = paragraphParameters.lineSettings
        var start = 0
        return try zip(lines, ends).map { line, end in
            guard start < end, end <= words.count else { throw BarenError("Invalid line margin range") }
            try JobDeadline.check()
            start = ParagraphLineContents(words, in: start..<end).words.startIndex
            if start == end {
                // Consecutive breaks at penalties, or at a discretionary
                // and the following glue, can leave an empty baseline.
                guard (end < words.count && words[end - 1].endsWithExplicitPenalty &&
                       words[end - 1].breakPenalty <= -10_000) || words[end - 1].isManualHyphenGlueBreak else {
                    throw Self.unsupportedMaterial
                }
                var flex = LineElasticity()
                flex.add(settings.left)
                flex.add(settings.right)
                return RomanMarginPacking(left: 0, right: 0,
                    shortfall: line.measure.widthSP - settings.left.widthSP - settings.right.widthSP, elasticity: flex)
            }
            // Unlike scoring, final line packing uses the actual right
            // glyph before parfillskip even when that glue is nonzero.
            // The initial penalty is retained in the output list. Only
            // the margin search skips it, after permitsMarginBreaks.
            let leftIndex = start == 0 ? firstEdge : start
            guard leftIndex >= start, leftIndex < end else { throw Self.unsupportedMaterial }
            let keepInitialKern = start == 0 && words[leftIndex].fragments.first?.explicitKern == true
            let left = try (keepInitialKern ? nil : edges?[leftIndex].leftSP) ?? (protruding
                ? margins(of: words[leftIndex], before: true, after: false).leftSP : 0)
            // Only empty lists let the search pass a discretionary.
            let rightIndex = words[end - 1].isDiscretionaryGlueBreak ? end - 2 : end - 1
            guard rightIndex >= start else { throw Self.unsupportedMaterial }
            let right = try edges?[rightIndex].rightSP ?? (protruding
                ? margins(of: words[rightIndex], before: false, after: true).rightSP : 0)
            var flex = LineElasticity()
            flex.add(settings.left)
            flex.add(settings.right)
            var natural = settings.left.widthSP + settings.right.widthSP - left - right
            for i in start..<end {
                natural += words[i].width
                for fragment in words[i].fragments { fragment.addElasticity(to: &flex) }
                if i > start {
                    natural += words[i].leadingGlue.widthSP
                    flex.add(words[i].leadingGlue)
                    for glue in words[i].additionalLeading {
                        natural += glue.widthSP
                        flex.add(glue)
                    }
                }
            }
            if end == words.count {
                natural += settings.lastLineFill.widthSP
                flex.add(settings.lastLineFill)
            }
            start = end
            return RomanMarginPacking(left: left, right: right, shortfall: line.measure.widthSP - natural, elasticity: flex)
        }
    }
}
