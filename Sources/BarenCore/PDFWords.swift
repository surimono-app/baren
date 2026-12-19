// The supported PDF subset has only ASCII names, numbers, dictionary and
// array delimiters, and operators. Whitespace belongs to the byte stream.
// Reject strings, comments, escapes and binary data instead of reinterpreting
// them as resource names or drawing commands.
enum PDFWords {
    static func read(_ text: String, catalogStrings: Bool = false) -> [String]? {
        guard text.utf8.count <= 65_536 else { return nil }
        let bytes = Array(text.utf8)
        var result: [String] = [], i = 0
        while i < bytes.count {
            let start = i
            let byte = bytes[i]
            i += 1
            switch byte {
            case 9, 10, 12, 13, 32: continue
            case 40 where catalogStrings: // Only a simple literal for /Lang, no escapes or nesting.
                while i < bytes.count, isWordByte(bytes[i]) { i += 1 }
                guard i < bytes.count, bytes[i] == 41 else { return nil }
                i += 1
            case 91, 93: break // [ ]
            case 60, 62: // << >>
                guard i < bytes.count, bytes[i] == byte else { return nil }
                i += 1
            case 47: // /
                while i < bytes.count, isWordByte(bytes[i]) { i += 1 }
                guard i > start + 1 else { return nil }
            default:
                guard isWordByte(byte) else { return nil }
                while i < bytes.count, isWordByte(bytes[i]) { i += 1 }
            }
            guard i - start <= 128, result.count < 8192 else { return nil }
            result.append(String(decoding: bytes[start..<i], as: UTF8.self))
        }
        return result
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 42, 43, 45, 46, 48...57, 65...90, 97...122: return true
        default: return false
        }
    }
}
