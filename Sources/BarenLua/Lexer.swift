/// Byte-oriented Lua 5.3 text tokens. Numeric evaluation belongs to LuaNumber.
struct LuaLexer {
    private static let sourceLimit = 1 << 20
    private static let numeralLimit = 1024
    private static let keywords: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function",
        "goto", "if", "in", "local", "nil", "not", "or", "repeat", "return",
        "then", "true", "until", "while",
    ]

    private let source: [UInt8]
    private let budget: LuaBudget
    private var offset = 0
    private var line = 1

    init(source: [UInt8], budget: LuaBudget) throws {
        guard source.count < Self.sourceLimit else {
            throw LuaError(.limit, 1, "Lua source must be smaller than 1 MiB")
        }
        guard source.first != 0x1b else {
            throw LuaError(.unsupported, 1, "binary Lua chunks are unsupported")
        }
        self.source = source
        self.budget = budget
    }

    // Read only as far as the parser needs. A later malformed string must
    // not mask an earlier syntax error. A token takes the line on which
    // it ends, including when the token is a multi-line string.
    mutating func next() throws -> LuaToken {
        while let byte = peek() {
            if Self.isNewline(byte) {
                try consumeNewline()
            } else if Self.isSpace(byte) {
                try advance()
            } else if byte == 45 && peek(1) == 45 {
                try consumeComment()
            } else {
                let kind = try readToken(startingWith: byte)
                // Include the flat node and operand arenas. Keep charges
                // independent of the host's pointer size.
                try budget.charge(line, work: 2, bytes: 608)
                return LuaToken(kind: kind, line: line)
            }
        }
        try budget.charge(line, bytes: 608)
        return LuaToken(kind: .eof, line: line)
    }

    private mutating func readToken(startingWith byte: UInt8) throws -> LuaToken.Kind {
        if Self.isLetter(byte) {
            let start = offset
            try advance()
            while let next = peek(), Self.isLetter(next) || Self.isDigit(next) {
                try advance()
            }
            let count = offset - start
            try budget.charge(line, work: count * 2, bytes: count * 2 + 64)
            guard count <= 256 else { throw LuaError(.limit, line, "Lua identifier too long") }
            let name = String(decoding: source[start..<offset], as: UTF8.self)
            return Self.keywords.contains(name) ? .symbol(name) : .name(name)
        }

        if Self.isDigit(byte) || (byte == 46 && peek(1).map(Self.isDigit) == true) {
            return try readNumeral()
        }

        switch byte {
        case 34, 39:
            return .literal(.bytes(try readShortString(quote: byte)))
        case 91:
            let start = offset
            if let level = try readLongOpening() {
                return .literal(.bytes(try readLongBody(level: level, isComment: false)))
            }
            guard offset == start + 1 else { throw syntax("invalid long string delimiter") }
            return .symbol("[")
        case 46:
            try advance()
            if try consume(46) {
                return try consume(46) ? .symbol("...") : .symbol("..")
            }
            return .symbol(".")
        case 47:
            try advance()
            return try consume(47) ? .symbol("//") : .symbol("/")
        case 58:
            try advance()
            return try consume(58) ? .symbol("::") : .symbol(":")
        case 60:
            try advance()
            if try consume(60) { return .symbol("<<") }
            return try consume(61) ? .symbol("<=") : .symbol("<")
        case 62:
            try advance()
            if try consume(62) { return .symbol(">>") }
            return try consume(61) ? .symbol(">=") : .symbol(">")
        case 61:
            try advance()
            return try consume(61) ? .symbol("==") : .symbol("=")
        case 126:
            try advance()
            return try consume(61) ? .symbol("~=") : .symbol("~")
        case 35, 37, 38, 40, 41, 42, 43, 44, 45, 59, 93, 94, 123, 124, 125:
            try advance()
            return .symbol(String(Unicode.Scalar(byte)))
        default:
            try budget.charge(line)
            throw syntax("invalid byte in Lua source")
        }
    }

    private mutating func readNumeral() throws -> LuaToken.Kind {
        let start = offset
        if peek() == 46 { try advance() }
        let startsWithZero = peek() == 48
        try advance()
        let hexadecimal = startsWithZero && (peek() == 88 || peek() == 120)
        if hexadecimal { try advance() }

        // Consume the full candidate, including dots and hex digits in a
        // decimal spelling. The number parser validates the resulting bytes.
        while let byte = peek() {
            if hexadecimal ? byte == 80 || byte == 112 : byte == 69 || byte == 101 {
                try extendNumeral(from: start)
                if peek() == 43 || peek() == 45 { try extendNumeral(from: start) }
            }
            guard let next = peek(), next == 46 || Self.hexDigit(next) != nil else { break }
            try extendNumeral(from: start)
        }

        let count = offset - start
        // Pay for the source slice before the number parser charges for conversion.
        try budget.charge(line, work: count * 2, bytes: count * 2 + 64)
        guard let value = try LuaNumber.parse(Array(source[start..<offset]), line: line, budget: budget) else {
            throw syntax("malformed number")
        }
        switch value {
        case .integer, .float:
            return .literal(value)
        default:
            throw syntax("malformed number")
        }
    }

    private mutating func extendNumeral(from start: Int) throws {
        guard offset - start < Self.numeralLimit else {
            throw LuaError(.limit, line, "Lua number exceeds 1024 bytes")
        }
        try advance()
    }

    private mutating func consumeComment() throws {
        try advance()
        try advance()
        if peek() == 91, let level = try readLongOpening() {
            _ = try readLongBody(level: level, isComment: true)
            return
        }
        while let next = peek(), !Self.isNewline(next) {
            try advance()
        }
    }

    /// Consume the first bracket and any equals signs, then the second
    /// bracket only if it is present.
    private mutating func readLongOpening() throws -> Int? {
        try advance()
        let start = offset
        while try consume(61) {}
        let level = offset - start
        return try consume(91) ? level : nil
    }

    private mutating func readLongBody(level: Int, isComment: Bool) throws -> [UInt8] {
        let startLine = line
        var result: [UInt8] = []
        if let byte = peek(), Self.isNewline(byte) {
            try consumeNewline()
        }
        while let byte = peek() {
            if byte == 93 {
                let start = offset
                try advance()
                let equalsStart = offset
                while try consume(61) {}
                if offset - equalsStart == level, try consume(93) {
                    return result
                }
                // A trailing ']' of a non-matching delimiter is still the
                // possible first byte of the next delimiter.
                if !isComment {
                    let count = offset - start
                    try budget.charge(line, work: count, bytes: count * 2 + 64)
                    result.append(contentsOf: source[start..<offset])
                }
            } else if Self.isNewline(byte) {
                try consumeNewline()
                if !isComment { try append(10, to: &result) }
            } else {
                try advance()
                if !isComment { try append(byte, to: &result) }
            }
        }
        let description = isComment ? "comment" : "string"
        throw syntax("unfinished long \(description) (starting at line \(startLine))")
    }

    private mutating func readShortString(quote: UInt8) throws -> [UInt8] {
        try advance()
        var result: [UInt8] = []
        while let byte = peek(), !Self.isNewline(byte) {
            try advance()
            if byte == quote { return result }
            if byte == 92 {
                try readEscape(into: &result)
            } else {
                try append(byte, to: &result)
            }
        }
        throw syntax("unfinished string")
    }

    private mutating func readEscape(into result: inout [UInt8]) throws {
        guard let marker = peek() else { throw syntax("unfinished string") }
        if Self.isNewline(marker) {
            try consumeNewline()
            try append(10, to: &result)
            return
        }
        if Self.isDigit(marker) {
            var value = 0
            for _ in 0..<3 {
                guard let byte = peek(), Self.isDigit(byte) else { break }
                try advance()
                value = value * 10 + Int(byte - 48)
            }
            guard let byte = UInt8(exactly: value) else { throw syntax("decimal escape too large") }
            try append(byte, to: &result)
            return
        }

        try advance()
        let byte: UInt8
        switch marker {
        case 34, 39, 92: byte = marker
        case 97: byte = 7
        case 98: byte = 8
        case 102: byte = 12
        case 110: byte = 10
        case 114: byte = 13
        case 116: byte = 9
        case 118: byte = 11
        case 120:
            let high = try requireHexDigit()
            let low = try requireHexDigit()
            byte = UInt8(high * 16 + low)
        case 117:
            try readUnicodeEscape(into: &result)
            return
        case 122:
            while let next = peek(), Self.isSpace(next) {
                if Self.isNewline(next) {
                    try consumeNewline()
                } else {
                    try advance()
                }
            }
            return
        default:
            throw syntax("invalid escape sequence")
        }
        try append(byte, to: &result)
    }

    private mutating func requireHexDigit() throws -> UInt32 {
        guard let byte = peek(), let digit = Self.hexDigit(byte) else {
            throw syntax("hexadecimal digit expected")
        }
        try advance()
        return digit
    }

    private mutating func readUnicodeEscape(into result: inout [UInt8]) throws {
        guard try consume(123) else { throw syntax("missing '{'") }
        var code = try requireHexDigit()
        while let byte = peek(), let digit = Self.hexDigit(byte) {
            try advance()
            code = code * 16 + digit
            guard code <= 0x10ffff else { throw syntax("UTF-8 value too large") }
        }
        guard try consume(125) else { throw syntax("missing '}'") }

        // Lua 5.3 encodes surrogate code points as bytes as well.
        switch code {
        case 0...0x7f:
            try append(UInt8(code), to: &result)
        case 0x80...0x7ff:
            try append(UInt8(0xc0 | code >> 6), to: &result)
            try append(UInt8(0x80 | code & 0x3f), to: &result)
        case 0x800...0xffff:
            try append(UInt8(0xe0 | code >> 12), to: &result)
            try append(UInt8(0x80 | (code >> 6) & 0x3f), to: &result)
            try append(UInt8(0x80 | code & 0x3f), to: &result)
        default:
            try append(UInt8(0xf0 | code >> 18), to: &result)
            try append(UInt8(0x80 | (code >> 12) & 0x3f), to: &result)
            try append(UInt8(0x80 | (code >> 6) & 0x3f), to: &result)
            try append(UInt8(0x80 | code & 0x3f), to: &result)
        }
    }

    private mutating func consumeNewline() throws {
        let first = source[offset]
        try advance()
        if let next = peek(), Self.isNewline(next), next != first {
            try advance()
        }
        line += 1
    }

    private func peek(_ ahead: Int = 0) -> UInt8? {
        let index = offset + ahead
        return index < source.count ? source[index] : nil
    }

    private mutating func advance() throws {
        try budget.charge(line)
        offset += 1
    }

    private mutating func consume(_ byte: UInt8) throws -> Bool {
        guard peek() == byte else { return false }
        try advance()
        return true
    }

    private func append(_ byte: UInt8, to result: inout [UInt8]) throws {
        try budget.charge(line, bytes: 2)
        result.append(byte)
    }

    private func syntax(_ message: String) -> LuaError {
        LuaError(.syntax, line, message)
    }

    private static func isNewline(_ byte: UInt8) -> Bool {
        byte == 10 || byte == 13
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || (9...13).contains(byte)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        byte == 95 || (65...90).contains(byte) || (97...122).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (48...57).contains(byte)
    }

    private static func hexDigit(_ byte: UInt8) -> UInt32? {
        switch byte {
        case 48...57: return UInt32(byte - 48)
        case 65...70: return UInt32(byte - 65) + 10
        case 97...102: return UInt32(byte - 97) + 10
        default: return nil
        }
    }
}
