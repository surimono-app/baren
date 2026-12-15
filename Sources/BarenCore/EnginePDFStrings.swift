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

    func pdfMatch(deferBranchAt depth: Int?) throws -> Int {
        let ignoreCase = try glueKeyword("icase")
        let count = try glueKeyword("subcount") ? integer(deferBranchAt: depth) : 10
        // Unlike pdfstrcmp, the regex library receives C strings. Both
        // operands are expanded before changing the job's saved matches.
        let pattern = try pdfStringOperand(deferBranchAt: depth).prefix { $0 != 0 }
        let subject = try pdfStringOperand(deferBranchAt: depth).prefix { $0 != 0 }
        do {
            let regex = try PDFMatch(pattern: Array(pattern), ignoreCase: ignoreCase, spend: spend)
            let bytes = Array(subject)
            guard let ranges = try regex.ranges(in: bytes, count: count, spend: spend) else {
                pdfLastMatch = []
                return 0
            }
            pdfLastMatch = ranges.map { range in range.map { bytes[$0] } }
            return 1
        } catch PDFMatch.Failure.malformed {
            // A failed regcomp leaves the preceding captures available.
            return -1
        } catch PDFMatch.Failure.unsupported {
            throw fail("Unsupported pdfmatch expression")
        } catch PDFMatch.Failure.limit {
            throw fail("PDF match limit exceeded")
        }
    }

    func pdfMatchTokens(at source: SourcePoint, deferBranchAt depth: Int?) throws -> [TeXToken] {
        let index = try integer(deferBranchAt: depth)
        guard index >= 0 else { throw fail("Bad match number", at: source) }
        guard pdfLastMatch.indices.contains(index), let bytes = pdfLastMatch[index] else {
            return symbolList("-1->", source)
        }
        try spend(1 + bytes.count / Self.cancellationInterval)
        var tokens = symbolList(String(bytes.startIndex) + "->", source)
        tokens.reserveCapacity(tokens.count + bytes.count)
        for byte in bytes {
            tokens.append(TeXToken(symbol: .character(Unicode.Scalar(byte), byte == 32 ? 10 : 12), point: source))
        }
        return tokens
    }
}
