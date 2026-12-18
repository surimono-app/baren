// A packed box is one node on the enclosing horizontal list. Its last
// fragment is visible again only after that box has been unpacked.
extension ParagraphWord {
    func hasPackedBox(endingAt end: Int) -> Bool {
        packedSpans.contains { $0.key + $0.value.count == end }
    }

    var endsInPackedBox: Bool { hasPackedBox(endingAt: fragments.count) }
    var exposedTrailingGlue: TeXGlue? { endsInPackedBox ? nil : trailingGlue }

    var lastKernSP: Int64 {
        if endsInPackedBox { return 0 }
        if let last = fragments.last {
            if last.explicitKern { return last.width }
            if !last.needsStockMeasurement, let slot = last.stockTail?.slot,
               let stock = try? StockTextFace.select(last.font, at: last.size) {
                return (try? stock.rightBoundaryKern(after: slot, at: last.size)) ?? 0
            }
            return 0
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
        if let last = fragments.last, !last.needsStockMeasurement,
           let slot = last.stockTail?.slot,
           let stock = try? StockTextFace.select(last.font, at: last.size),
           let boundary = stock.metrics.rightBoundaryCharacter,
           case .kern? = stock.metrics.pairAction(after: slot, before: boundary) {
            // A zero-dimensional kern is still a node. In particular,
            // a small font size can round a nonzero TFM kern to 0 sp.
            throw EngineDiagnostic(point: point, reason: "Removing a font boundary kern from a horizontal list is unsupported")
        }
        return .none
    }
}
