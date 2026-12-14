extension EngineJob {
    // pdfTeX compares the serialized, expanded token lists as unsigned bytes.
    // TeX octets, UTF-8 source scalars and control-word separators must not
    // be normalized by Swift's Unicode string comparison.
    func pdfStringOperand(deferBranchAt depth: Int?) throws -> [UInt8] {
        let tokens = try expandedPDFTokens(deferBranchAt: depth)
        let limit = ProjectInputs.fileLimit
        var bytes: [UInt8] = []
        bytes.reserveCapacity(tokens.count)
        try spellTokens(tokens) { part, spelling in
            guard bytes.count <= limit else { return }
            if spelling == .single, part.unicodeScalars.allSatisfy({ $0.value <= 255 }) {
                for scalar in part.unicodeScalars {
                    bytes.append(UInt8(scalar.value))
                    if bytes.count > limit { break }
                }
            } else {
                bytes.append(contentsOf: part.utf8.prefix(limit + 1 - bytes.count))
            }
        }
        guard bytes.count <= limit else { throw fail("PDF string limit exceeded") }
        try spend(1 + bytes.count / Self.cancellationInterval)
        return bytes
    }
}
