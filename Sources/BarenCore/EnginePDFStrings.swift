// pdfTeX's four expandable byte conversions (pdftex.web, utils.c).
// The result of str_toks is made of other-character tokens and real spaces,
// independent of the current catcodes. Keep raw octets for pdfTeX jobs.
// The opt-in scalar bridge decodes text returned by the byte primitives.
enum PDFTeXEscape: String, CaseIterable {
    case hex = "pdfescapehex", decode = "pdfunescapehex"
    case name = "pdfescapename", string = "pdfescapestring"

    static let names = Set(allCases.map(\.rawValue))
    private static let digits = Array("0123456789ABCDEF".utf8)
    private static let delimiters = Set("#%()/<>[]{}".utf8)

    func convert(_ bytes: [UInt8], in job: EngineJob, at source: SourcePoint) throws -> [TeXToken] {
        let scalarResult = self == .decode && job.state.categories.readsLuaScalars
        var decoded: [UInt8] = []
        var tokens: [TeXToken] = []
        if !scalarResult { tokens.reserveCapacity(min(bytes.count, 250_000)) }
        func emit(_ byte: UInt8) throws {
            guard tokens.count + decoded.count < 250_000 else {
                throw job.fail("Expanded token list is too large", at: source)
            }
            if scalarResult { decoded.append(byte) }
            else { tokens.append(TeXToken(symbol: .character(Unicode.Scalar(byte), byte == 32 ? 10 : 12), point: source)) }
        }
        func hexPair(_ byte: UInt8) throws {
            try emit(Self.digits[Int(byte >> 4)])
            try emit(Self.digits[Int(byte & 15)])
        }
        var high: UInt8?
        for (index, byte) in bytes.enumerated() {
            if index % EngineJob.cancellationInterval == 0 {
                try JobDeadline.check()
                try job.spend()
            }
            switch self {
            case .hex:
                try hexPair(byte)
            case .decode:
                // Ignore non-hex bytes. Pad a trailing high nibble with zero.
                let nibble: UInt8
                switch byte {
                case 48...57: nibble = byte - 48
                case 65...70: nibble = byte - 55
                case 97...102: nibble = byte - 87
                default: continue
                }
                if let first = high {
                    try emit(first | nibble)
                    high = nil
                } else { high = nibble << 4 }
            case .name:
                if byte == 0 { continue }
                if byte < 33 || byte > 126 || Self.delimiters.contains(byte) {
                    try emit(35)
                    try hexPair(byte)
                } else { try emit(byte) }
            case .string:
                if byte < 33 || byte > 126 {
                    try emit(92)
                    try emit(48 + (byte >> 6))
                    try emit(48 + ((byte >> 3) & 7))
                    try emit(48 + (byte & 7))
                } else {
                    if byte == 40 || byte == 41 || byte == 92 { try emit(92) }
                    try emit(byte)
                }
            }
        }
        if let high { try emit(high) }
        if scalarResult { return try job.luaPDFText(decoded[...], at: source) }
        return tokens
    }
}

extension EngineJob {
    // A match can end in the middle of a scalar. Do not replace bad input
    // with U+FFFD or insert byte-valued tokens into a scalar token list.
    fileprivate func luaPDFText(_ bytes: ArraySlice<UInt8>, at source: SourcePoint) throws -> [TeXToken] {
        try JobDeadline.check()
        guard let text = String(validating: bytes, as: UTF8.self) else {
            throw fail("Invalid UTF-8 in PDF string result", at: source)
        }
        try spend(1 + bytes.count / Self.cancellationInterval)
        return symbolList(text, source, rawUTF8: true)
    }

    // pdfTeX compares the serialized, expanded token lists as unsigned bytes.
    // TeX octets, UTF-8 source scalars and control-word separators must not
    // be normalized by Swift's Unicode string comparison.
    func pdfStringOperand(deferBranchAt depth: Int?) throws -> [UInt8] {
        try driverStringBytes(expandedPDFTokens(deferBranchAt: depth))
    }

    // Both pdfTeX strings and dvips stream literals serialize TeX octets.
    func driverStringBytes(_ tokens: [TeXToken]) throws -> [UInt8] {
        let limit = ProjectInputs.fileLimit
        var bytes: [UInt8] = []
        bytes.reserveCapacity(tokens.count)
        try spellTokens(tokens) { part, spelling in
            guard bytes.count <= limit else { return }
            if !state.categories.readsLuaScalars, spelling == .single,
               part.unicodeScalars.allSatisfy({ $0.value <= 255 }) {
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
        if state.categories.readsLuaScalars {
            tokens += try luaPDFText(bytes, at: source)
            return tokens
        }
        tokens.reserveCapacity(tokens.count + bytes.count)
        for byte in bytes {
            tokens.append(TeXToken(symbol: .character(Unicode.Scalar(byte), byte == 32 ? 10 : 12), point: source))
        }
        return tokens
    }
}
