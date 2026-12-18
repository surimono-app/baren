/// Material returned by an output routine must run before the already
/// composed suffix, which in turn precedes any interrupted older return.
/// Store the next contribution at the end to avoid repeatedly rebuilding
/// the unread tail when output is nested.
struct ReturnedOutputContributions {
    static let limit = 65_536
    private var pending: [NativeOutputContribution] = []
    private(set) var generation = 0
    var hasPending: Bool { !pending.isEmpty }

    mutating func prepend(_ returned: [NativeOutputContribution], followedBy suffix: [NativeOutputContribution]) throws {
        let available = Self.limit - pending.count
        guard returned.count <= available, suffix.count <= available - returned.count else {
            throw BarenError("Returned native output material limit exceeded")
        }
        guard !returned.isEmpty || !suffix.isEmpty else { return }
        // Check both lists before changing the generation that tells the
        // page builder whether it needs to reconsider the source node.
        generation += 1
        pending.append(contentsOf: suffix.reversed())
        pending.append(contentsOf: returned.reversed())
    }

    mutating func next() throws -> NativeOutputContribution? {
        guard hasPending else { return nil }
        try JobDeadline.check()
        return pending.removeLast()
    }
}
