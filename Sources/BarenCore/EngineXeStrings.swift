extension EngineJob {
    // XeTeX compares the code units in its UTF-16 string pool. Scalar
    // order differs for supplementary characters, and Swift String
    // equality would collapse distinct canonical spellings.
    func xeStringOperand(deferBranchAt depth: Int?) throws -> [UInt16] {
        let tokens = try expandedBracedTokens("XeTeX string", deferBranchAt: depth)
        let limit = ProjectInputs.fileLimit
        var bytes = 0, units: [UInt16] = []
        units.reserveCapacity(min(limit, tokens.count))
        try spellTokens(tokens) { part, _ in
            guard bytes <= limit else { return }
            bytes += part.utf8.count
            if bytes <= limit { units.append(contentsOf: part.utf16) }
        }
        guard bytes <= limit else { throw fail("XeTeX string limit exceeded") }
        try spend(1 + bytes / Self.cancellationInterval)
        return units
    }
}
