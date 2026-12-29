// Independent Swift implementation. Behavior reference: u_open_in,
// get_uni_c and input_line in XeTeX_ext.c (TeX Live r70630).
// Decode one physical line before TeX tokenization. The caller supplies
// the file budget. Normalization, if enabled, is per line.
struct XeTeXInput: Sendable {
    enum Encoding: String, Sendable {
        case utf8, utf16le, utf16be, bytes
        case mappedUTF8 = "utf-8"
        case latin1
    }

    // All offsets are zero-based byte positions in the original input.
    // During decoding, lineLimit and decodedLimit point to the offending
    // unit. Expansion during normalization is charged to the whole line,
    // so these failures point to the start of its content instead.
    enum Failure: Error, Equatable {
        case fileLimit
        case decodedLimit(Int)
        case unsupportedEncoding
        case autoForOpenFile
        case truncatedUnit(Int)
        case unsupportedSequence(Int)
        case lineLimit(Int)
    }

    struct Line: Sendable {
        let number: Int
        let encoding: Encoding
        let text: String
        // Offsets into the original file. Include discarded spaces, but
        // exclude the signature and the physical line terminator.
        let bytes: Range<Int>
        // Count substitutions by any decoder. A literal U+FFFD is not a
        // substitution. Only the built-in utf8 path calls badutf8warning.
        let replacements: Int
        let firstReplacement: Int?
        // U+FFFF is reserved by the reference normalizer. Report its
        // removal separately from character decoding and trailing spaces.
        let removedNoncharacters: Int
        var utf8Warnings: Int { encoding == .utf8 ? replacements : 0 }
        var firstUTF8Warning: Int? { encoding == .utf8 ? firstReplacement : nil }
    }

    private let input: [UInt8]
    private let fileLimit: Int
    private(set) var decodedByteCount = 0
    private(set) var encoding: Encoding
    private(set) var position = 0
    private(set) var nextLineNumber = 1
    private var skipLF = false

    static func mode(_ name: String) throws -> Encoding? {
        guard name.utf8.count <= 10, name.utf8.allSatisfy({ $0 < 128 }) else {
            throw Failure.unsupportedEncoding
        }
        switch name.lowercased() {
        case "auto": return nil
        case "iso-8859-1": return .latin1
        case "utf16":
            #if _endian(little)
            return .utf16le
            #else
            return .utf16be
            #endif
        case let other:
            guard let mode = Encoding(rawValue: other) else { throw Failure.unsupportedEncoding }
            return mode
        }
    }

    init(bytes: [UInt8], encoding: Encoding? = nil, fileLimit: Int) throws {
        guard bytes.count <= fileLimit else { throw Failure.fileLimit }
        input = bytes
        self.fileLimit = fileLimit
        if let encoding {
            self.encoding = encoding
        } else if bytes.starts(with: [0xfe, 0xff]) {
            self.encoding = .utf16be
            position = 2
        } else if bytes.starts(with: [0xff, 0xfe]) {
            self.encoding = .utf16le
            position = 2
        } else if bytes.first == 0, bytes.count == 1 || bytes[1] != 0 {
            self.encoding = .utf16be
        } else if bytes.count >= 2, bytes[0] != 0, bytes[1] == 0 {
            self.encoding = .utf16le
        } else {
            self.encoding = .utf8
            if bytes.starts(with: [0xef, 0xbb, 0xbf]) { position = 3 }
        }
    }

    // xetex.web, \XeTeXinputencoding. Only the default for opening a
    // file can be automatic. A rejected change leaves the file untouched.
    mutating func select(_ encoding: Encoding?) throws {
        guard let encoding else { throw Failure.autoForOpenFile }
        self.encoding = encoding
    }

    mutating func nextLine(limit: Int, normalization: Int64 = 0, checkpoint: () throws -> Void) throws -> Line? {
        var cursor = position
        var size = decodedByteCount
        var start = position
        var skip = skipLF
        var scalars = [Unicode.Scalar]()
        var kept = 0
        let normalizing = normalization == 1 || normalization == 2
        var removed = 0
        var repairs = 0
        var first: Int?
        var end = cursor
        var nextSkip = false
        var found = false
        try checkpoint()
        while cursor < input.count {
            let count = scalars.count + removed
            if count > 0, count.isMultiple(of: 1024) { try checkpoint() }
            let offset = cursor
            let value = try read(at: &cursor)
            // Count the full decoded file, including spaces and terminators
            // discarded below. A single raw byte can expand to three bytes.
            let scalar = value ?? "\u{fffd}"
            let width = scalar.utf8.count
            guard width <= fileLimit - size else { throw Failure.decodedLimit(offset) }
            size += width
            if skip {
                skip = false
                if value == "\n" {
                    start = cursor
                    continue
                }
            }
            found = true
            if value == "\r" || value == "\n" {
                end = offset
                nextSkip = value == "\r"
                break
            }
            guard count < limit else { throw Failure.lineLimit(offset) }
            // In TECkit 2.5.12 a literal U+FFFF is the decomposition
            // sentinel. It contributes to input limits and offsets but
            // cannot separate marks or protect trailing spaces.
            if normalizing && scalar.value == 0xffff {
                removed += 1
                end = cursor
                continue
            }
            if value == nil {
                repairs += 1
                if first == nil { first = offset }
            }
            scalars.append(scalar)
            if value != " " { kept = scalars.count }
            end = cursor
        }
        // All decoding and budget checks precede the cursor update.
        guard found else {
            decodedByteCount = size
            position = cursor
            skipLF = false
            return nil
        }
        var text = String(String.UnicodeScalarView(scalars.prefix(kept)))
        if normalizing {
            let normalized: String
            do {
                normalized = try XeCanonical.normalize(text, composing: normalization == 1,
                                                       limit: limit, context: .xeInputLine,
                                                       checkpoint: checkpoint)
            } catch XeCanonical.Failure.limit {
                throw Failure.lineLimit(start)
            }
            // Keep the full cost of the decoded line, even if the result is shorter.
            let extra = max(0, normalized.utf8.count - text.utf8.count)
            guard extra <= fileLimit - size else { throw Failure.decodedLimit(start) }
            size += extra
            text = normalized
        }
        if scalars.count + removed >= 1024 { try checkpoint() }
        let result = Line(number: nextLineNumber, encoding: encoding, text: text,
                          bytes: start..<end, replacements: repairs, firstReplacement: first,
                          removedNoncharacters: removed)
        decodedByteCount = size
        position = cursor
        skipLF = nextSkip
        nextLineNumber += 1
        return result
    }

    // A nil scalar represents a unit replaced by U+FFFD. A literal U+FFFD
    // is a valid scalar and must not count as a decoding repair.
    private func read(at cursor: inout Int) throws -> Unicode.Scalar? {
        let start = cursor
        switch encoding {
        case .mappedUTF8:
            return readMappedUTF8(at: &cursor)
        case .bytes, .latin1:
            cursor += 1
            return Unicode.Scalar(input[start])
        case .utf16be, .utf16le:
            let high = try unit(at: cursor)
            cursor += 2
            if (0xdc00...0xdfff).contains(high) { return nil }
            if !(0xd800...0xdbff).contains(high) { return Unicode.Scalar(high) }
            let low = try unit(at: cursor)
            guard (0xdc00...0xdfff).contains(low) else {
                // XeTeX pushes the next unit back without another surrogate
                // check. A saved high surrogate has no scalar representation.
                if (0xd800...0xdbff).contains(low) { throw Failure.unsupportedSequence(cursor) }
                return nil
            }
            cursor += 2
            return Unicode.Scalar(0x10000 + (high - 0xd800) * 1024 + (low - 0xdc00))
        case .utf8:
            let lead = input[cursor]
            cursor += 1
            // XeTeX reads a continuation byte on its own as a character
            // with that value. A five- or six-byte lead consumes only itself.
            if lead < 0xc0 { return Unicode.Scalar(lead) }
            if lead >= 0xf8 { return nil }
            let count: Int
            var code: UInt32
            switch lead {
            case 0xc0...0xdf: count = 1; code = UInt32(lead & 0x1f)
            case 0xe0...0xef: count = 2; code = UInt32(lead & 0x0f)
            case 0xf0...0xf7: count = 3; code = UInt32(lead & 7)
            default: throw Failure.unsupportedSequence(start)
            }
            for _ in 0..<count {
                guard cursor < input.count, input[cursor] & 0xc0 == 0x80 else { return nil }
                code = (code << 6) | UInt32(input[cursor] & 0x3f)
                cursor += 1
            }
            // Wait for the continuation before rejecting an overlong
            // sequence. An incomplete C0 or C1 lead is a repairable error.
            // Encoded surrogate values are outside the supported input.
            if count == 1 && code < 0x80 || count == 2 && code < 0x800 ||
                count == 3 && code < 0x10000 ||
                (0xd800...0xdfff).contains(code) {
                throw Failure.unsupportedSequence(start)
            }
            return Unicode.Scalar(code)
        }
    }

    // With the hyphenated name, the reference routes the line through
    // the UTF-8 converter. Each ill-formed maximal subpart maps to U+FFFD
    // without the warning emitted by the built-in "utf8" decoder. Leave
    // the next byte (including a line terminator) for the next read.
    private func readMappedUTF8(at cursor: inout Int) -> Unicode.Scalar? {
        let lead = input[cursor]
        cursor += 1
        if lead < 0x80 { return Unicode.Scalar(lead) }

        let remaining: Int
        var code: UInt32
        switch lead {
        case 0xc2...0xdf: remaining = 1; code = UInt32(lead & 0x1f)
        case 0xe0...0xef: remaining = 2; code = UInt32(lead & 0x0f)
        case 0xf0...0xf4: remaining = 3; code = UInt32(lead & 7)
        default: return nil
        }
        for index in 0..<remaining {
            guard cursor < input.count else { return nil }
            let byte = input[cursor]
            guard byte & 0xc0 == 0x80 else { return nil }
            if index == 0 {
                if lead == 0xe0 && byte < 0xa0 || lead == 0xed && byte >= 0xa0 ||
                    lead == 0xf0 && byte < 0x90 || lead == 0xf4 && byte >= 0x90 {
                    return nil
                }
            }
            cursor += 1
            code = (code << 6) | UInt32(byte & 0x3f)
        }
        return Unicode.Scalar(code)
    }

    private func unit(at i: Int) throws -> UInt32 {
        guard input.count - i >= 2 else { throw Failure.truncatedUnit(i) }
        let a = UInt32(input[i])
        let b = UInt32(input[i + 1])
        return encoding == .utf16le ? (b << 8) | a : (a << 8) | b
    }
}
