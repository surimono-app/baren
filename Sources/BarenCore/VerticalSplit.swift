// The insertion builder and \vsplit score exactly the same prefix. The
// insertion also needs its complete extent and the penalty at that point.
struct VerticalBreak: Sendable {
    let cut: Int
    let heightAndDepth: Int64
    let penalty: Int64

    // Scoring a break needs dimensions and legal breakpoints only. Keep
    // the actual boxes, specials and deferred operations with their owner.
    enum Item {
        case box(height: Int64, depth: Int64)
        case glue(TeXGlue)
        case kern(Int64)
        case penalty(Int64)
        case mark
        case previousDepth

        init(_ node: PackedVerticalNode) {
            switch node {
            case .box(let box): self = .box(height: box.height, depth: box.depth)
            case let .rule(_, up, down, _): self = .box(height: up, depth: down)
            case .glue(let glue, _): self = .glue(glue)
            case .kern(let width): self = .kern(width)
            case .penalty(let amount): self = .penalty(amount)
            case .mark, .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration:
                self = .mark
            case .previousDepth: self = .previousDepth
            }
        }
    }

    static func select(_ nodes: [PackedVerticalNode], target: Int64, maxDepth: Int64) throws -> Self {
        try select(items: nodes.lazy.map(Item.init), target: target, maxDepth: maxDepth)
    }

    static func select<Items: RandomAccessCollection>(items: Items, target: Int64, maxDepth: Int64) throws -> Self
        where Items.Element == Item, Items.Index == Int {
        var height: Int64 = 0, depth: Int64 = 0
        var flex = PageFlex(), bestCost = PageBreakCost.awful
        var best = Self(cut: items.startIndex, heightAndDepth: 0, penalty: 0), followsBox = false
        for i in items.startIndex...items.endIndex {
            try JobDeadline.check()
            let node = i < items.endIndex ? items[i] : nil
            let penalty: Int64?
            switch node {
            case nil: penalty = -PageBreakCost.forbidden
            case .penalty(let amount): penalty = amount
            case .glue where followsBox: penalty = 0
            case .kern where i + 1 < items.endIndex:
                if case .glue = items[i + 1] { penalty = 0 } else { penalty = nil }
            default: penalty = nil
            }
            if let penalty, penalty < PageBreakCost.forbidden {
                let cost = PageBreakCost.score(total: height, goal: target, flex: flex, penalty: penalty)
                if cost <= bestCost {
                    bestCost = cost
                    best = Self(cut: i, heightAndDepth: height + depth, penalty: penalty)
                }
                if cost == PageBreakCost.awful || penalty <= -PageBreakCost.forbidden { break }
            }
            followsBox = false
            switch node {
            case let .box(up, down):
                height += depth + up
                depth = down
                followsBox = true
            case .glue(let glue):
                try flex.add(glue)
                height += depth + glue.widthSP
                depth = 0
            case .kern(let width):
                height += depth + width
                depth = 0
            case .mark: followsBox = true
            case .penalty, .previousDepth, nil: break
            }
            if depth > maxDepth {
                height += depth - maxDepth
                depth = maxDepth
            }
        }
        return best
    }
}

// TeX's vert_break evaluates material preceding the breakpoint. The depth
// held over from the last box is capped by splitmaxdepth, just as in vpack.
extension EngineJob {
    func splitVerticalRegister(at point: SourcePoint) throws -> StoredHorizontalBox? {
        let index = try boxIndex()
        guard try glueKeyword("to") else { throw fail("Expected to after a vertical split register") }
        let target = try readDimension()
        splitMarks = TeXMarkSnapshot()
        splitDiscardList.removeAll(keepingCapacity: true)
        guard let original = state.boxes[index] else { return nil }
        guard let nodes = original.verticalList else { throw fail("Cannot split a horizontal box") }
        let depth = state.dimensions["splitmaxdepth", default: 1_073_741_823]
        let cut = try VerticalBreak.select(nodes, target: target, maxDepth: depth).cut
        let head = nodes[..<cut]
        splitMarks.advance(head.lazy.compactMap { if case let .mark(mark, _) = $0 { return mark }; return nil })
        let first = try packVerticalNodes(Array(head), to: .to(target), maxDepth: depth, at: point)
        let headPacking = lastBoxPacking
        let remainder = prunedVerticalTop(nodes[cut...], skip: glue(.parameter("splittopskip")))
        let rest = try remainder.isEmpty ? nil
            : packVerticalNodes(remainder, to: .natural, maxDepth: 1_073_741_823, at: point)
        // TeX packages the remainder before the returned head. Keep existing
        // material identities while exposing the last actual pack, the head.
        lastBoxPacking = headPacking
        // Splitting changes the contents of the register in place. Any
        // enclosing group that sees this same register also sees its remainder.
        state.boxes[index] = rest
        for level in saved.indices.reversed() {
            guard saved[level].boxes[index]?.id == original.id else { break }
            saved[level].boxes[index] = rest
        }
        return first
    }

    private func prunedVerticalTop(_ nodes: ArraySlice<PackedVerticalNode>, skip: TeXGlue) -> [PackedVerticalNode] {
        var retained: [PackedVerticalNode] = []
        for i in nodes.indices {
            let height: Int64
            switch nodes[i] {
            case .box(let box): height = box.height
            case .rule(_, let up, _, _): height = up
            case .mark, .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration: retained.append(nodes[i]); continue
            case .glue, .kern, .penalty:
                if state.savingVDiscards > 0 { splitDiscardList.append(nodes[i]) }
                continue
            case .previousDepth: continue
            }
            let adjusted = skip.adjustedForFirstBox(height: height)
            return retained + [.glue(adjusted)] + nodes[i...]
        }
        return retained
    }
}
