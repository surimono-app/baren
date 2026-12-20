/// Byte cursor for the data section of a verified terminal file. Operand
/// arrays and strings have their own grammars, never a general operand stack.
struct GnuplotCursor {
    let bytes: [UInt8]
    let source: SourcePoint
    private(set) var index: Int = 0

    func error(_ message: String) -> EngineDiagnostic {
        EngineDiagnostic(point: source, reason: "\(message) at Gnuplot byte \(index)")
    }

    mutating func peek() -> UInt8? {
        while index < bytes.count {
            switch bytes[index] {
            case 9, 10, 32: index += 1
            case 37:
                while index < bytes.count, bytes[index] != 10 { index += 1 }
            default: return bytes[index]
            }
        }
        return nil
    }

    mutating func word() throws -> String {
        guard let byte = peek() else { throw error("Missing terminal operator") }
        let start = index
        switch byte {
        case 91, 93: index += 1
        default:
            while index < bytes.count {
                switch bytes[index] {
                case 9, 10, 32, 37, 40, 41, 91, 93: break
                default: index += 1; continue
                }
                break
            }
        }
        guard (1...32).contains(index - start) else { throw error("Invalid terminal token") }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    mutating func require(_ words: String...) throws {
        for expected in words {
            guard try word() == expected else { throw error("Expected \(expected)") }
        }
    }

    mutating func number() throws -> Double {
        guard let first = peek() else { throw error("Missing number") }
        // Most coordinates are short signed integers. Decimal operands use
        // the same finite, bounded grammar as other vector graphics.
        let start = index
        if first == 45 { index += 1 }
        let digits = index
        var value = 0
        while index < bytes.count, (48...57).contains(bytes[index]) {
            value = value * 10 + Int(bytes[index] - 48)
            index += 1
            guard value <= 65_536, index - start <= 32 else { throw error("Oversized number") }
        }
        if index > digits, index == bytes.count || [9, 10, 32, 37, 91, 93].contains(bytes[index]) {
            return Double(first == 45 ? -value : value)
        }
        index = start
        guard let decimal = PDFDrawing.decimal(try word()) else { throw error("Invalid number") }
        return decimal
    }

    mutating func literal() throws -> [UInt8] {
        guard peek() == 40 else { throw error("Missing label string") }
        index += 1
        var result: [UInt8] = []
        while index < bytes.count {
            var byte = bytes[index]
            index += 1
            if byte == 41 { return result }
            guard byte >= 32, byte != 40, result.count < 256 else { throw error("Unsupported label string") }
            if byte == 92 {
                guard index < bytes.count, [40, 41, 92].contains(bytes[index]) else { throw error("Invalid label escape") }
                byte = bytes[index]
                index += 1
            }
            result.append(byte)
        }
        throw error("Unterminated label string")
    }
}
