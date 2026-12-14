// The insertion builder and \vsplit score exactly the same prefix. The
// insertion also needs its complete extent and the penalty at that point.
struct VerticalBreak: Sendable {
    let cut: Int
    let heightAndDepth: Int64
    let penalty: Int64

    static func select(_ nodes: [PackedVerticalNode], target: Int64, maxDepth: Int64) throws -> Self {
        var height: Int64 = 0, depth: Int64 = 0
        var flex = PageFlex(), bestCost = PageBreakCost.awful
        var best = Self(cut: 0, heightAndDepth: 0, penalty: 0), followsBox = false
        for i in 0...nodes.count {
            try JobDeadline.check()
            let node = i < nodes.count ? nodes[i] : nil
            let penalty: Int64?
            switch node {
            case nil: penalty = -PageBreakCost.forbidden
            case .penalty(let amount): penalty = amount
            case .glue where followsBox: penalty = 0
            case .kern where i + 1 < nodes.count:
                if case .glue = nodes[i + 1] { penalty = 0 } else { penalty = nil }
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
            case .box(let box):
                height += depth + box.height
                depth = box.depth
                followsBox = true
            case let .rule(_, up, down, _):
                height += depth + up
                depth = down
                followsBox = true
            case .glue(let glue, _):
                try flex.add(glue)
                height += depth + glue.widthSP
                depth = 0
            case .kern(let width):
                height += depth + width
                depth = 0
            case .mark, .deferredIO, .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration: followsBox = true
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
            let adjusted = TeXGlue(widthSP: max(0, skip.widthSP - height), stretch: skip.stretch, shrink: skip.shrink)
            return retained + [.glue(adjusted)] + nodes[i...]
        }
        return retained
    }
}
