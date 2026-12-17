/// One expansion allowance per interpreter. Borrowed token slices consume no
/// new tokens. Materializing them is charged in the job that makes the copy.
struct ExpansionBudget {
    private static let limit = 5_000_000
    private(set) var allocated = 0

    // A failed lookahead must leave the ordinary reader's allowance intact.
    func canAllocate(_ count: Int) -> Bool {
        count <= Self.limit - allocated
    }

    // Include the attempted allocation in the diagnostic work counters even
    // on failure, just as for the ordinary token-frame path.
    mutating func charge(_ count: Int) -> Bool {
        allocated += count
        return allocated <= Self.limit
    }
}

extension EngineJob {
    func chargeExpansion(_ count: Int, at origin: SourcePoint? = nil) throws {
        guard expansion.charge(count) else { throw fail("TeX expansion limit exceeded", at: origin) }
    }
}
