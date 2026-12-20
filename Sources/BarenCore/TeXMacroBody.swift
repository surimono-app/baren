// Most definitions are a single Array. A normalized, argument-free append
// may instead share a bounded set of immutable token ranges. A new append
// replaces the range table, never an existing array or an active frame.
struct TeXMacroBody: RandomAccessCollection {
    private let flat: [TeXToken]
    let segments: TeXTokenSegments?

    init(_ tokens: [TeXToken]) { flat = tokens; segments = nil }
    init(_ segments: TeXTokenSegments) { flat = []; self.segments = segments }

    var startIndex: Int { 0 }
    var endIndex: Int { segments?.count ?? flat.count }
    subscript(index: Int) -> TeXToken { segments?[index] ?? flat[index] }

    var plain: [TeXToken]? { segments == nil ? flat : nil }
    var ranges: [ArraySlice<TeXToken>] {
        segments?.slices ?? (flat.isEmpty ? [] : [flat[...]])
    }

    // A let or a group snapshot can share immutable tokens. Compare
    // storage only while both buffers are alive. This is sufficient for
    // identity, never a reason to reject an equal, separately built body.
    func sharesTokens(with other: Self) -> Bool {
        if let segments { return segments === other.segments }
        guard other.segments == nil, flat.count == other.flat.count else { return false }
        return flat.isEmpty || flat.withUnsafeBufferPointer { left in
            other.flat.withUnsafeBufferPointer { right in left.baseAddress == right.baseAddress }
        }
    }

    func tokens(in job: EngineJob) throws -> [TeXToken] {
        guard let segments else { return flat }
        return try job.macroBodyCache.materialize(segments, in: job)
    }
}

// This cache belongs to a single interpreter. A child may inherit macro
// definitions but must pay for its own contiguous copies. Keep at most one
// definition limit's worth of tokens and a small number of recent arrays.
// A discarded copy is charged again only if it must actually be rebuilt.
struct MacroBodyCache {
    private var entries: [(source: TeXTokenSegments, tokens: [TeXToken])] = []
    private var total = 0

    mutating func materialize(_ source: TeXTokenSegments, in job: EngineJob) throws -> [TeXToken] {
        if let entry = entries.first(where: { $0.source === source }) { return entry.tokens }
        try JobDeadline.check()
        try job.chargeExpansion(source.count)
        var tokens: [TeXToken] = []
        tokens.reserveCapacity(source.count)
        for slice in source.slices {
            try JobDeadline.check()
            tokens.append(contentsOf: slice)
        }
        if tokens.count <= 250_000 {
            while entries.count >= 16 || total + tokens.count > 250_000 {
                total -= entries.removeFirst().tokens.count
            }
            entries.append((source, tokens))
            total += tokens.count
        }
        return tokens
    }
}
