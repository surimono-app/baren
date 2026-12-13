/// An intact box follows its marks through column composition. The public
/// document keeps only intervals in final paint order. Copies get fresh
/// identities even when they refer to the same stored material.
final class DVIBoxIdentity: Sendable {
    let parent: DVIBoxIdentity?
    let depth: Int

    init(parent: DVIBoxIdentity? = nil) {
        self.parent = parent
        self.depth = (parent?.depth ?? 0) + 1
    }
}

/// Inclusive paint-order interval. Entries are in opening order, with an
/// enclosing box preceding its children when the first painted mark is shared.
public struct DVIBoxRange: Codable, Sendable, Equatable {
    public let first: Int
    public let last: Int
    // The fixed dvips driver rejects the push that reaches STACKSIZE (500).
    static let maxDepth = 499
}

extension BarenPage {
    mutating func retainDVIBoxRanges() throws {
        guard let order = paintOrder else { return }
        var ranges: [DVIBoxRange] = []
        var active: [(box: DVIBoxIdentity, slot: Int)] = []
        func close(at end: Int) {
            let slot = active.removeLast().slot
            ranges[slot] = DVIBoxRange(first: ranges[slot].first, last: end)
        }
        for (index, step) in order.enumerated() {
            var box: DVIBoxIdentity?
            switch step.kind {
            case "run": box = runs[step.index].dviBox
            case "rule": box = rules[step.index].dviBox
            default: box = nil
            }
            if box === active.last?.box { continue }
            // The ink pass has already consumed color operations. Enforce the
            // driver stack bound only for pages using these position ranges.
            guard (box?.depth ?? 0) <= DVIBoxRange.maxDepth else {
                throw BarenError("Unsupported nested DVI box structure")
            }
            var entering: [DVIBoxIdentity] = []
            while let child = box {
                if child.depth <= active.count, active[child.depth - 1].box === child { break }
                entering.append(child)
                box = child.parent
            }
            while active.count > (box?.depth ?? 0) { close(at: index - 1) }
            for child in entering.reversed() {
                active.append((child, ranges.count))
                ranges.append(DVIBoxRange(first: index, last: index))
            }
        }
        while !active.isEmpty { close(at: order.count - 1) }
        dviBoxRanges = ranges.isEmpty ? nil : ranges
    }
}
