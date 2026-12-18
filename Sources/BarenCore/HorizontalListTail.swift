// A packed box is one node on the enclosing horizontal list. Its last
// fragment is visible again only after that box has been unpacked.
extension ParagraphWord {
    func hasPackedBox(endingAt end: Int) -> Bool {
        packedSpans.contains { $0.key + $0.value.count == end }
    }

    var endsInPackedBox: Bool { hasPackedBox(endingAt: fragments.count) }

    // An expandable test can read the list while the final ligature
    // program is still open. Only a settled run has a boundary node.
    private func boundaryKern() throws -> Int64? {
        guard let last = fragments.last, !last.needsStockMeasurement, let slot = last.stockTail?.slot else {
            return nil
        }
        let stock = try StockTextFace.select(last.font, at: last.size)
        return try stock.rightBoundaryKernNode(after: slot, at: last.size)
    }

    func lastKernSP() throws -> Int64 {
        if endsInPackedBox { return 0 }
        if let last = fragments.last {
            if last.explicitKern { return last.width }
            return try boundaryKern() ?? 0
        }
        return leadingEndsInKern ? additionalLeading.last?.widthSP ?? 0 : 0
    }

    // The caller has already put the previous word back on the line.
    mutating func clearParagraphPenalty() {
        endsWithExplicitPenalty = false
        breakPenalty = 0
        lineBreakExtra = nil
        lineBreakStarred = false
        if emptyDiscardableSegment {
            emptyDiscardableSegment = false
            fragments.removeAll()
        }
    }

    enum RemovedKern { case fragment, leading, none }

    mutating func removeLastKern(at point: SourcePoint) throws -> RemovedKern {
        guard !endsInPackedBox else { return .none }
        if let last = fragments.last, last.explicitKern {
            fragments.removeLast()
            width -= last.width
            return .fragment
        }
        if fragments.isEmpty, leadingEndsInKern {
            _ = try takeLeadingKern()
            return .leading
        }
        if try boundaryKern() != nil {
            // A zero-dimensional kern is still a node. In particular,
            // a small font size can round a nonzero TFM kern to 0 sp.
            throw EngineDiagnostic(point: point, reason: "Removing a font boundary kern from a horizontal list is unsupported")
        }
        return .none
    }

    // The paragraph owns leading gaps and their breakpoints. Only
    // remove nodes that belong to the current horizontal list here.
    mutating func removeTrailingGlue(insideBox: Bool, using textFaces: LayoutTextMetrics) throws {
        if let last = fragments.last, last.flexGlue != nil {
            guard !endsInPackedBox else { return }
            let prefix = leaderPrefixExtents.removeValue(forKey: fragments.count - 1)
            width -= last.width
            fragments.removeLast()
            if last.japaneseSpacingAdjustment && !last.automaticJapaneseGlue,
               fragments.last?.japanese != nil, fragments.last?.endsJapaneseBox == false, !endsInPackedBox {
                // Unboxing exposes the actual JFM node. Removing it
                // must also suppress its regeneration on the next pack.
                fragments[fragments.count - 1].suppressesTrailingJFM = true
            }
            if let prefix {
                self.height = prefix.height
                self.depth = prefix.depth
            } else if last.verticalRule != nil || last.leader != nil {
                let height = (last.verticalRule?.height ?? last.leader?.height ?? 0) - last.shiftedBaselineSP
                let depth = (last.verticalRule?.depth ?? last.leader?.depth ?? 0) + last.shiftedBaselineSP
                // Removing a shorter leader cannot change either maximum.
                // Zero dimensions also cannot lower the nonnegative extent.
                if (height > 0 && height >= self.height) || (depth > 0 && depth >= self.depth) {
                    try recomputeHorizontalExtents(using: textFaces)
                }
            }
        } else if insideBox, let last = fragments.last,
                  !last.endsJapaneseBox, let glyph = last.japanese, !endsInPackedBox,
                  case .glue? = try glyph.font.pairAdjustment(from: glyph.code, to: 0) {
            // pTeX has already appended the trailing JFM glue when
            // \unskip arrives. We compute it later during packing.
            // Suppress only this side of the pair, retaining the
            // character for automatic mixed-script spacing.
            fragments[fragments.count - 1].suppressesTrailingJFM = true
        }
    }

    mutating func recomputeHorizontalExtents(using textFaces: LayoutTextMetrics) throws {
        leaderPrefixExtents.removeAll()
        self.height = 0
        self.depth = 0
        boxNestingDepth = 0
        var index = 0
        while index < fragments.count {
            if let span = packedSpans[index] {
                self.height = max(self.height, span.height)
                self.depth = max(self.depth, span.depth)
                boxNestingDepth = max(boxNestingDepth, (span.raw?.boxNestingDepth ?? 0) + 1)
                index += span.count
                continue
            }
            let fragment = fragments[index]
            var height: Int64 = 0, depth: Int64 = 0
            if let glyph = fragment.encodedGlyph { height = glyph.height; depth = glyph.depth }
            else if let japanese = fragment.japanese {
                let metric = try japanese.font.metrics().dimensions(of: japanese.font.metricCode(japanese.code), at: japanese.font.sizeSP)
                height = metric.heightSP; depth = metric.depthSP
            } else if let leader = fragment.leader { height = leader.height; depth = leader.depth }
            else if let box = fragment.formula?.box { height = box.ascentSP; depth = box.descentSP }
            else if let rule = fragment.verticalRule { height = rule.height ?? 0; depth = rule.depth ?? 0 }
            else if !fragment.text.isEmpty {
                let tfm = try textFaces.metrics(for: fragment.font, at: fragment.size)
                let slots = try textFaces.profile == .computerModern
                    ? StockTextFace.select(fragment.font, at: fragment.size).shape(fragment.text, at: fragment.size).glyphs.map(\.slot)
                    : Array(fragment.text.utf8)
                for slot in slots {
                    height = max(height, tfm.height(of: slot, at: fragment.size) ?? 0)
                    depth = max(depth, tfm.depth(of: slot, at: fragment.size) ?? 0)
                }
            }
            self.height = max(self.height, height - fragment.shiftedBaselineSP)
            self.depth = max(self.depth, depth + fragment.shiftedBaselineSP)
            index += 1
        }
    }
}
