import BarenParagraph

// Freeze the horizontal adjustment before returning to the enclosing list.
// Glue and inline math then consume it in their original order.
struct HorizontalBoxPacking {
    let target: Int64
    private let adjustment: LineGlueAdjustment

    init(_ word: ParagraphWord, width: HorizontalBoxWidth, alignment: LineGlueAdjustment?,
         at source: SourcePoint, observe: ((BoxPackingObservation) -> Void)?) throws {
        guard word.boxNestingDepth < 512 else {
            throw EngineDiagnostic(point: source, reason: "Stored horizontal box nesting limit exceeded (512 levels)")
        }
        if word.boxNestingDepth >= 64, word.fragments.contains(where: { $0.mark?.deferredOperationID != nil }) {
            throw EngineDiagnostic(point: source, reason: "Stored horizontal box nesting with deferred writes exceeds 64 levels")
        }
        switch width {
        case .natural: target = word.width
        case .to(let value): target = value
        case .spread(let delta): target = word.width + delta
        }
        if let alignment {
            adjustment = alignment
            observe?(.unavailable("alignment row packing"))
        } else {
            var elasticity = LineElasticity()
            for fragment in word.fragments { fragment.addElasticity(to: &elasticity) }
            let shortfall = target - word.width
            adjustment = LineGlueAdjustment(shortfallSP: shortfall, elasticity: elasticity)
            observe?(.known(try elasticity.packingBadness(shortfallSP: shortfall, hasNodes: !word.fragments.isEmpty)))
        }
    }

    // The caller retains a separate raw list for unboxing. Only fix the
    // painted widths, leaving rule dimensions open for a measured box.
    func resolve(_ content: inout ParagraphWord, retainingRunningRules: Bool) throws -> Int64 {
        var linkBox: PDFLinkBox?
        var cumulative = adjustment
        var used: Int64 = 0
        for index in content.fragments.indices {
            if let glue = content.fragments[index].flexGlue {
                // pTeX rounds implicit kanji spacing independently.
                if content.fragments[index].automaticJapaneseGlue {
                    var single = adjustment
                    content.fragments[index].width = try single.width(of: glue)
                } else { content.fragments[index].width = try cumulative.width(of: glue) }
                content.fragments[index].flexGlue = nil
            }
            if content.fragments[index].verticalRule != nil { content.fragments[index].bindPDFLink(to: &linkBox) }
            if !retainingRunningRules { content.fragments[index].resolveRule(height: content.height, depth: content.depth) }
            try content.fragments[index].packInlineMath(using: &cumulative)
            used += content.fragments[index].width
        }
        return used
    }
}

extension ParagraphWord {
    // Nested boxes own their own rules. The parent may only change the
    // dimensions of rules directly inside the current box.
    func directRunningRules() -> [Int: (height: Int64?, depth: Int64?)] {
        var rules: [Int: (height: Int64?, depth: Int64?)] = [:]
        var index = 0
        while index < fragments.count {
            if let nested = packedSpans[index] { index += nested.count; continue }
            if let spec = fragments[index].verticalRule { rules[index] = spec }
            index += 1
        }
        return rules
    }
}
