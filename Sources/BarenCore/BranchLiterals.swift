// Only the body validation pass builds this index. Any parameter marker
// (including ##) discards it, so offsets never depend on a substitution.
struct BranchLiteralIndex {
    private var start = 0
    private var lengths: [Int: Int] = [:]
    private var overflow = false

    init?(count: Int) {
        // Limit the size of definitions that retain extra metadata.
        guard (4...8192).contains(count) else { return nil }
    }

    mutating func observe(_ token: TeXToken, at offset: Int) {
        guard !overflow else { return }
        if case .character(let scalar, let category) = token.symbol,
           (10...12).contains(category), scalar.value < 128,
           !token.protected, !token.frozenRelax, !token.alignmentEnd,
           token.alignmentRead == 0, token.spelling == .single { return }
        endRun(at: offset)
        start = offset + 1
    }

    private mutating func endRun(at end: Int) {
        // Bound both the distance of a jump and the number of entries.
        // Longer strings keep the ordinary reader, without chunking.
        let length = end - start
        guard (4...64).contains(length) else { return }
        guard lengths.count < 64 else { overflow = true; return }
        lengths[start] = length
    }

    mutating func finish(at end: Int) -> [Int: Int]? {
        endRun(at: end)
        return overflow || lengths.isEmpty ? nil : lengths
    }
}
