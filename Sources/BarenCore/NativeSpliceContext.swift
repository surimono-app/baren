/// The previous list, captured before unboxing. Matching a box in the new
/// list cannot retroactively authorize leaders, rules or stream changes.
enum NativeSpliceContext {
    case initial
    case continuation
    case afterBox

    private enum Gap {
        case outside
        case box
        case needsBox
    }

    /// Validate the entire list before the engine allocates write IDs,
    /// emits a single node or hands a forced break to the page builder.
    func accepts(_ nodes: [PackedVerticalNode], writes: [Int: TeXFileState.Deferred]) -> Bool {
        var sawBreak = false
        var eligible = self != .initial
        var gap = Gap.outside
        for (index, node) in nodes.enumerated() {
            switch node {
            case .box(let box):
                guard accepts(box, writes: writes) else { return false }
                gap = .box
                // The first list needs a box beyond a forced break.
                if sawBreak { eligible = true }
            case .penalty(let value):
                if value <= -10_000 { sawBreak = true }
            case .glue(let glue, let leader):
                if self == .afterBox { continue }
                // Paragraph and baseline glue can be adjacent. Penalties
                // between them do not close a gap or complete the list.
                guard gap != .outside, leader == nil, glue.stretch.order == 0,
                      glue.shrink.order == 0 else { return false }
                gap = .needsBox
            case .kern:
                if self == .afterBox { continue }
                // An inner box can insert baseline glue after a kern.
                // A trailing kern still needs a successor outside this list.
                guard index > 0, index + 1 < nodes.count,
                      case .box = nodes[index - 1] else { return false }
                switch nodes[index + 1] {
                case .box, .glue: gap = .needsBox
                default: return false
                }
            case .mark, .previousDepth:
                guard gap != .needsBox else { return false }
                gap = .outside
            case .rule:
                guard self == .afterBox else { return false }
            case .deferredIO(let id, let savesPosition, _):
                guard self == .afterBox, !savesPosition, accepts(writes[id]?.operation) else { return false }
            case .color, .positionedSpecial, .destination, .pageSpecial, .pgfDeclaration:
                return false
            }
        }
        return eligible && gap != .needsBox
    }

    private func accepts(_ box: StoredHorizontalBox, writes: [Int: TeXFileState.Deferred]) -> Bool {
        guard box.canSpliceOnOuterList, box.contentOffset == 0 else { return false }
        // A copy can remap only the writes owned by the measured box.
        if !box.rawWrites.isEmpty {
            let owned = Set(box.writes)
            guard box.rawWrites.allSatisfy(owned.contains) else { return false }
        }
        return box.writes.allSatisfy { accepts(writes[$0]?.operation) }
    }

    private func accepts(_ operation: TeXFileState.Operation?) -> Bool {
        switch operation {
        case .write: return true
        case .open, .close: return self == .afterBox
        case .label, .contents, .savePosition, nil: return false
        }
    }
}
