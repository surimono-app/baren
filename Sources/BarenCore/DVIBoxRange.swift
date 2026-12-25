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

// Fragment offsets in packed boxes refer to their original child list.
// Walk it iteratively so a nested box gets its own DVI push and pop. A
// flattened interval would let its last character change the next H.S.
struct DVIBoxCursor {
    private struct Level {
        let tag: DVIBoxIdentity
        let start: Int
        let end: Int
        let children: [Int: ParagraphWord.PackedSpan]
    }
    private var active: [Level] = []

    mutating func box(at index: Int, in word: ParagraphWord) throws -> DVIBoxIdentity? {
        while let top = active.last, index >= top.end { active.removeLast() }
        while true {
            let parent = active.last
            let spans = parent?.children ?? word.packedSpans
            guard let span = spans[index - (parent?.start ?? 0)], !span.isDiscretionaryReplacement else {
                return parent?.tag
            }
            guard span.count > 0,
                  index + span.count <= (parent?.end ?? word.fragments.count) else {
                throw BarenError("Unsupported nested DVI box structure")
            }
            active.append(Level(tag: DVIBoxIdentity(parent: parent?.tag), start: index, end: index + span.count,
                                children: span.raw?.packedSpans ?? [:]))
        }
    }
}

/// Inclusive paint-order interval. Entries are in opening order, with an
/// enclosing box preceding its children when the first painted mark is shared.
///
/// - Experimental: This declaration can change in a minor release.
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
