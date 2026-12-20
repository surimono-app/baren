/// Restricted PDF 1.4 syntax for single-page vector imports. No indirect
/// lengths, object streams, incremental updates, or recovery by scanning
/// through binary data. See ISO 32000-1, sections 7.2, 7.3, and 7.5.
struct PDFByteReader {
    private(set) var bytes: ArraySlice<UInt8>

    init(_ bytes: ArraySlice<UInt8>) { self.bytes = bytes }

    static func space(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 10 || byte == 13 || byte == 9 || byte == 12
    }

    mutating func skipSpace() {
        while let byte = bytes.first, Self.space(byte) { bytes.removeFirst() }
    }

    mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
        guard count >= 0, count <= bytes.count else { throw BarenError("Truncated PDF object") }
        defer { bytes.removeFirst(count) }
        return bytes.prefix(count)
    }

    mutating func literal(_ text: String) throws {
        guard bytes.starts(with: text.utf8) else { throw BarenError("Unexpected PDF structure") }
        bytes.removeFirst(text.utf8.count)
    }

    private static func regular(_ byte: UInt8) -> Bool {
        switch byte {
        case 37, 40, 41, 47, 60, 62, 91, 93, 123, 125: return false
        default: return (33...126).contains(byte)
        }
    }

    mutating func token() throws -> String {
        skipSpace()
        guard let head = bytes.first else { throw BarenError("Missing PDF token") }
        let input = bytes
        bytes.removeFirst()
        switch head {
        case 91, 93: break
        case 60, 62:
            guard bytes.first == head else { throw BarenError("Expected PDF dictionary delimiter") }
            bytes.removeFirst()
        default:
            guard head == 47 || Self.regular(head) else { throw BarenError("Unexpected PDF token") }
            while let byte = bytes.first, Self.regular(byte) {
                guard input.count - bytes.count < 64 else { throw BarenError("Oversized PDF token") }
                bytes.removeFirst()
            }
        }
        return String(decoding: input[..<bytes.startIndex], as: UTF8.self)
    }

    mutating func expect(_ value: String) throws {
        guard try token() == value else { throw BarenError("Expected PDF token " + value) }
    }

    mutating func consume(_ value: String) throws -> Bool {
        var copy = self
        guard try copy.token() == value else { return false }
        self = copy
        return true
    }

    mutating func unsigned() throws -> Int {
        let value = try token()
        guard value.utf8.allSatisfy({ (48...57).contains($0) }), let result = Int(value) else {
            throw BarenError("Expected nonnegative PDF integer")
        }
        return result
    }

    mutating func reference() throws -> Int {
        let number = try unsigned()
        try expect("0")
        try expect("R")
        return number
    }

    mutating func finish() throws {
        skipSpace()
        guard bytes.isEmpty else { throw BarenError("Unexpected trailing PDF data") }
    }

    /// The caller has consumed the opening dictionary and any required
    /// color-space fields. The rest must be just the length and optional Flate.
    mutating func stream(limit: Int) throws -> [UInt8] {
        try expect("/Length")
        let length = try unsigned()
        let compressed = try consume("/Filter")
        if compressed { try expect("/FlateDecode") }
        try expect(">>")
        skipSpace()
        try literal("stream\n")
        guard length > 0, limit > 0 else { throw BarenError("Invalid PDF stream length") }
        let payload = try take(length)
        if bytes.first == 10 { bytes.removeFirst() }
        try literal("endstream")
        try finish()
        if compressed {
            var decoder = try PNGInflate(Array(payload))
            return try decoder.decode(upTo: limit)
        }
        guard payload.count <= limit else { throw BarenError("PDF stream limit exceeded") }
        return Array(payload)
    }
}

/// All offsets come from one dense, fixed-width cross-reference table.
/// The order of the indirect objects in the file is otherwise unrestricted.
struct PDFObjectTable {
    let root, info: Int
    private let objects: [Int: ArraySlice<UInt8>]
    var count: Int { objects.count }

    func reader(_ number: Int) throws -> PDFByteReader {
        guard let bytes = objects[number] else { throw BarenError("Missing PDF object") }
        return PDFByteReader(bytes)
    }

    init(_ data: [UInt8]) throws {
        try JobDeadline.check()
        guard data.count <= ProjectInputs.fileLimit,
              data.starts(with: "%PDF-1.4\n".utf8) else { throw BarenError("Unsupported PDF header or size") }
        let tail = data.suffix(48)
        guard let marker = tail.lastIndex(of: 115), marker > 0, data[marker - 1] == 10 else {
            throw BarenError("Missing PDF cross-reference offset")
        }
        var trailer = PDFByteReader(data[marker...])
        try trailer.literal("startxref\n")
        let start = try trailer.unsigned()
        try trailer.literal("\n%%EOF")
        try trailer.finish()
        guard start > 9, start < marker, data[start - 1] == 10 else {
            throw BarenError("Invalid PDF cross-reference offset")
        }
        var table = PDFByteReader(data[start..<marker])
        try table.literal("xref\n0 ")
        let size = try table.unsigned()
        guard (3...65).contains(size) else { throw BarenError("Invalid PDF object count") }
        try table.literal("\n0000000000 65535 f \n")
        var entries: [(position: Int, id: Int)] = []
        for id in 1..<size {
            let digits = try table.take(10)
            guard digits.allSatisfy({ (48...57).contains($0) }),
                  let position = Int(String(decoding: digits, as: UTF8.self)),
                  position >= 9, position < start else { throw BarenError("Invalid PDF object offset") }
            try table.literal(" 00000 n \n")
            entries.append((position, id))
        }
        try table.literal("trailer\n")
        try table.expect("<<")
        try table.expect("/Size")
        guard try table.unsigned() == size else { throw BarenError("Inconsistent PDF trailer size") }
        try table.expect("/Info")
        info = try table.reference()
        try table.expect("/Root")
        root = try table.reference()
        try table.expect(">>")
        try table.finish()
        guard info != root, (1..<size).contains(info), (1..<size).contains(root) else {
            throw BarenError("Invalid PDF root or info reference")
        }

        entries.sort { $0.position < $1.position }
        let header = data[9..<entries[0].position]
        // One optional binary comment after the version identifier.
        if !header.isEmpty {
            guard header.count <= 256, header.first == 37, header.last == 10,
                  !header.dropLast().contains(10), !header.contains(13) else {
                throw BarenError("Unexpected data after PDF header")
            }
        }
        entries.append((start, 0))
        var result: [Int: ArraySlice<UInt8>] = [:]
        for (entry, next) in zip(entries, entries.dropFirst()) {
            guard entry.position < next.position else { throw BarenError("Duplicate PDF object offset") }
            var object = PDFByteReader(data[entry.position..<next.position])
            try object.literal("\(entry.id) 0 obj\n")
            let suffix = "\nendobj\n".utf8
            guard object.bytes.count > suffix.count, object.bytes.suffix(suffix.count).elementsEqual(suffix) else {
                throw BarenError("Missing PDF object terminator")
            }
            result[entry.id] = object.bytes.dropLast(suffix.count)
        }
        objects = result
    }
}
