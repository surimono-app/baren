// A packed box is one node on the enclosing horizontal list. Its last
// fragment is visible again only after that box has been unpacked.
extension ParagraphWord {
    func hasPackedBox(endingAt end: Int) -> Bool {
        packedSpans.contains { $0.key + $0.value.count == end }
    }

    var endsInPackedBox: Bool { hasPackedBox(endingAt: fragments.count) }
    var exposedTrailingGlue: TeXGlue? { endsInPackedBox ? nil : trailingGlue }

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
}
