// Saved positions are backend state, not scoped TeX registers. They change only
// when a physical page traverses the corresponding nonpainting node.
final class TeXSavedPosition {
    var xSP: Int64 = 0
    var ySP: Int64 = 0
}

struct ShippedTeXOperation {
    let id: Int
    let page: Int64
    let marks: TeXMarkSnapshot
    let xSP: Int64?
    let ySP: Int64?
}

extension EngineJob {
    @discardableResult
    func appendSavedPosition(at source: SourcePoint, emitNode: Bool = true) throws -> Int {
        guard let id = try fileOperation(.savePosition, immediate: false, at: source, emitNode: emitNode) else {
            throw fail("A saved position must remain deferred", at: source)
        }
        return id
    }

    func saveShippedPosition(x: Int64?, y: Int64?) throws {
        guard let x, let y else { throw fail("Missing physical location for a saved-position node") }
        guard state.magnification == 1000 else {
            throw fail("Non-default physical page magnification is not supported by the renderer")
        }
        let height = readerPageFrame?.height ?? state.dimensions["pdfpageheight", default: 0]
        guard height > 0 else {
            throw fail("Saved positions with an automatic page height derived from the shipped box are unsupported")
        }
        // Standard TeX coordinates start at its truncated one-inch origin.
        // Reader layout instead supplies absolute physical margins and applies
        // its scale to the same final Page IR used to draw the page.
        let physicalX = readerPageFrame?.physical(x) ?? PageCoordinateOrigin.texPosition(x)
        let physicalY = readerPageFrame?.physical(y) ?? PageCoordinateOrigin.texPosition(y)
        let fromBottom = height - physicalY
        guard (-2_147_483_647...2_147_483_647).contains(physicalX),
              (-2_147_483_647...2_147_483_647).contains(fromBottom) else {
            throw fail("Saved position exceeds the TeX integer range")
        }
        savedPosition.xSP = physicalX
        savedPosition.ySP = fromBottom
    }
}

extension BarenPage {
    /// An event replay preserves the original job's messages. Drop its
    /// position markers from the copy, keeping every other painting step.
    func withoutDeferredOperations() throws -> BarenPage {
        guard rules.contains(where: { $0.deferredIO != nil }) else { return self }
        var paint = self
        _ = try paint.takeDeferredLocations()
        return paint
    }

    /// Bind writes to fully transformed positions in list order. Copies of
    /// the same box can repeat one operation ID at several physical locations.
    mutating func takeShippedOperations(_ ids: [Int], pageNumber: Int64,
                                        marks: TeXMarkSnapshot,
                                        removedColumnMarkers: Bool = false) throws -> [ShippedTeXOperation] {
        let locations = try takeDeferredLocations(removedColumnMarkers: removedColumnMarkers)
        var occurrences: [Int: Int] = [:]
        return ids.map { id in
            let occurrence = occurrences[id, default: 0]
            occurrences[id] = occurrence + 1
            let position = locations[id].flatMap { $0.indices.contains(occurrence) ? $0[occurrence] : nil }
            return ShippedTeXOperation(id: id, page: pageNumber, marks: marks,
                                       xSP: position?.x, ySP: position?.y)
        }
    }

    /// Extract positions only after every enclosing box and page transformation.
    /// The IDs retain list order independently of the page's painting order.
    private mutating func takeDeferredLocations(removedColumnMarkers: Bool = false) throws -> [Int: [(x: Int64, y: Int64)]] {
        var positions: [Int: [(x: Int64, y: Int64)]] = [:]
        var retained: [PageRule] = []
        var ruleIndices: [Int: Int] = [:]
        for (index, rule) in rules.enumerated() {
            if let id = rule.deferredIO {
                positions[id, default: []].append((rule.xSP, rule.ySP))
            } else {
                ruleIndices[index] = retained.count
                retained.append(rule)
            }
        }
        // Even after stripping a replayed column's job-local markers,
        // the provisional page may still have an order solely for I/O.
        guard !positions.isEmpty || removedColumnMarkers else { return positions }
        rules = retained
        paintOrder = paintOrder?.compactMap { step in
            guard step.kind == "rule" else { return step }
            return ruleIndices[step.index].map { PaintStep(kind: "rule", index: $0) }
        }
        // A zero-width divider or a ruleless note can leave a kernel
        // black reset beside the write. Preserve the actual steps until
        // shipout resolves inherited ink, just as anchors need placement.
        guard paths == nil, rules.allSatisfy({ $0.rotationAnchorID != nil }),
              let order = paintOrder else { return positions }
        var nextRun = 0, resetDepth = 0
        for step in order {
            switch step.kind {
            case "rule": continue
            case "run" where step.index == nextRun: nextRun += 1
            case "columnBlackPush": resetDepth += 1
            case "colorPop" where resetDepth > 0: resetDepth -= 1
            default: return positions // Explicit colors or reordered runs.
            }
        }
        if nextRun == runs.count, resetDepth == 0 {
            if rules.isEmpty && order.count == runs.count { paintOrder = nil }
            anchorOnlyPaintOrder = paintOrder != nil
        }
        return positions
    }
}

extension MathBox {
    var deferredOperationIDs: [Int] {
        paintOrder.compactMap { step in
            step.kind == "rule" ? rules[step.index].deferredIO : nil
        }
    }

    mutating func remapDeferredOperations(_ replacements: [Int: Int]) {
        for index in rules.indices {
            if let id = rules[index].deferredIO, let replacement = replacements[id] {
                rules[index].deferredIO = replacement
            }
        }
    }

    mutating func suppressDeferredWrites() {
        guard rules.contains(where: { $0.deferredIO != nil && !$0.savesPosition }) else { return }
        var retained: [MathRule] = []
        var replacements: [Int: Int] = [:]
        for (index, rule) in rules.enumerated() where rule.deferredIO == nil || rule.savesPosition {
            replacements[index] = retained.count
            retained.append(rule)
        }
        rules = retained
        paintOrder = paintOrder.compactMap { step in
            step.kind == "rule" ? replacements[step.index].map { PaintStep(kind: "rule", index: $0) } : step
        }
    }
}

extension Fragment {
    var storedOperationIDs: [Int] {
        deferredOperationIDs + (leader?.fragments.flatMap(\.storedOperationIDs) ?? [])
    }

    var deferredOperationIDs: [Int] {
        if let id = mark?.deferredOperationID { return [id] }
        return formula?.box.deferredOperationIDs ?? []
    }

    mutating func remapDeferredOperations(_ replacements: [Int: Int]) {
        if let leader {
            var fragments = leader.fragments
            for index in fragments.indices { fragments[index].remapDeferredOperations(replacements) }
            self.leader = HorizontalLeader(alignment: leader.alignment, width: leader.width, height: leader.height, depth: leader.depth, fragments: fragments)
        }
        if let id = mark?.deferredOperationID, let replacement = replacements[id] {
            if case .savePosition = mark { mark = .savePosition(replacement) } else { mark = .write(replacement) }
        }
        if let formula, !formula.box.deferredOperationIDs.isEmpty {
            var box = formula.box
            box.remapDeferredOperations(replacements)
            self.formula = InlineFormula(box, surround: formula.surround, closingSurround: formula.closingSurround,
                                         discardableTail: formula.discardableTail)
        }
    }

    // A later definition can become the first physical label when an
    // output routine drops a column. Reattach it at the matching write
    // inside this copy of the formula. A saved box can still be reused.
    mutating func recoverMathDestinations(_ replacements: [Int: String]) {
        guard !replacements.isEmpty, let formula,
              formula.box.deferredOperationIDs.contains(where: { replacements[$0] != nil }) else { return }
        var box = formula.box
        box.paintOrder = []
        for step in formula.box.paintOrder {
            if step.kind == "rule" {
                let rule = formula.box.rules[step.index]
                if let id = rule.deferredIO, let name = replacements[id] {
                    box.paintOrder.append(PaintStep(kind: "rule", index: box.rules.count))
                    box.rules.append(MathRule(xSP: rule.xSP, ySP: rule.ySP, widthSP: 0, heightSP: 0,
                                              rotationAnchorID: name))
                }
            }
            box.paintOrder.append(step)
        }
        self.formula = InlineFormula(box, surround: formula.surround, closingSurround: formula.closingSurround,
                                     discardableTail: formula.discardableTail)
    }

    mutating func suppressDeferredMathWrites() {
        if let formula, !formula.box.deferredOperationIDs.isEmpty {
            var box = formula.box
            box.suppressDeferredWrites()
            self.formula = InlineFormula(box, surround: formula.surround, closingSurround: formula.closingSurround,
                                         discardableTail: formula.discardableTail)
        }
    }
}
