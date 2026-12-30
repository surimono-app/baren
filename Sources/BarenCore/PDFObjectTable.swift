/// Restricted PDF 1.3–1.7 syntax for single-page vector imports. No
/// object streams, incremental updates, or recovery by scanning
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
        // File offsets, references, lengths and dimensions are all bounded
        // well below this limit. Reject larger tokens at the same stage
        // on 32-bit Wasm and 64-bit native hosts.
        let value = try token()
        guard value.utf8.allSatisfy({ (48...57).contains($0) }), let result = Int32(value) else {
            throw BarenError("Expected nonnegative PDF integer")
        }
        return Int(result)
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

    // Each dictionary supplies its own finite set of keys. Reading a key
    // consumes it once, so order is immaterial and duplicates never win.
    mutating func key(_ available: inout Set<String>) throws -> String? {
        if try consume(">>") { return nil }
        guard let key = available.remove(try token()) else {
            throw BarenError("Unsupported or duplicate PDF dictionary field")
        }
        return key
    }

    /// The caller consumed the dictionary opening and any verified
    /// color-space fields. Only page contents opt into indirect lengths.
    mutating func stream(limit: Int, lengthObject: (Int) throws -> Int = { _ in
        throw BarenError("Unsupported indirect PDF stream length")
    }) throws -> [UInt8] {
        var keys: Set = ["/Filter", "/Length"]
        var length: Int?
        while let field = try key(&keys) {
            if field == "/Filter" {
                try expect("/FlateDecode")
            } else {
                let value = try unsigned()
                if try consume("0") {
                    try expect("R")
                    length = try lengthObject(value)
                } else {
                    length = value
                }
            }
        }
        let compressed = !keys.contains("/Filter")
        guard let length, length > 0, limit > 0 else { throw BarenError("Invalid PDF stream length") }
        skipSpace()
        try literal("stream")
        try lineEnd(allowCR: false)
        let payload = try take(length)
        if bytes.first == 10 || bytes.first == 13 { try lineEnd() }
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
    let minorVersion, root: Int
    let info: Int?
    private let objects: [Int: ArraySlice<UInt8>]
    var count: Int { objects.count }

    func reader(_ number: Int) throws -> PDFByteReader {
        guard let bytes = objects[number] else { throw BarenError("Missing PDF object") }
        return PDFByteReader(bytes)
    }

    init(_ data: [UInt8]) throws {
        try JobDeadline.check()
        guard data.count <= ProjectInputs.fileLimit, data.count > 9,
              data.starts(with: "%PDF-1.".utf8), (51...55).contains(data[7]) else {
            throw BarenError("Unsupported PDF header or size")
        }
        minorVersion = Int(data[7]) - 48
        var header = PDFByteReader(data[8...])
        try header.lineEnd()
        let first = header.bytes.startIndex
        let tail = data.suffix(48)
        guard let marker = tail.lastIndex(of: 115), marker > first,
              Self.endsLine(data[marker - 1]) else {
            throw BarenError("Missing PDF cross-reference offset")
        }
        var trailer = PDFByteReader(data[marker...])
        try trailer.literal("startxref")
        try trailer.lineEnd()
        let start = try trailer.unsigned()
        try trailer.lineEnd()
        try trailer.literal("%%EOF")
        try trailer.finish()
        guard start > first, start < marker, Self.endsLine(data[start - 1]) else {
            throw BarenError("Invalid PDF cross-reference offset")
        }
        var table = PDFByteReader(data[start..<marker])
        try table.literal("xref")
        try table.lineEnd()
        try table.literal("0 ")
        let size = try table.unsigned()
        guard (3...65).contains(size) else { throw BarenError("Invalid PDF object count") }
        try table.lineEnd()
        try table.literal("0000000000 65535 f")
        try table.entryEnd()
        var entries: [(position: Int, id: Int)] = []
        for id in 1..<size {
            let digits = try table.take(10)
            guard digits.allSatisfy({ (48...57).contains($0) }),
                  let position = Int(String(decoding: digits, as: UTF8.self)),
                  position >= first, position < start else { throw BarenError("Invalid PDF object offset") }
            try table.literal(" 00000 n")
            try table.entryEnd()
            entries.append((position, id))
        }
        try table.literal("trailer")
        try table.lineEnd()
        (root, info) = try table.trailer(size: size)

        entries.sort { $0.position < $1.position }
        // One optional binary comment after the version identifier.
        if entries[0].position != first {
            let line = data[first..<entries[0].position]
            guard line.count <= 256, line.first == 37, let end = line.firstIndex(where: Self.endsLine) else {
                throw BarenError("Unexpected data after PDF header")
            }
            var newline = PDFByteReader(line[end...])
            try newline.lineEnd()
            guard newline.bytes.isEmpty else { throw BarenError("Unexpected data after PDF header") }
        }
        entries.append((start, 0))
        var result: [Int: ArraySlice<UInt8>] = [:]
        for (entry, next) in zip(entries, entries.dropFirst()) {
            guard entry.position < next.position else { throw BarenError("Duplicate PDF object offset") }
            var object = PDFByteReader(data[entry.position..<next.position])
            try object.literal("\(entry.id) 0 obj")
            try object.lineEnd()
            // Check the suffix at the next recorded offset. Never search
            // for "endobj" inside a (possibly binary) stream.
            var body = object.bytes
            if body.suffix(2).elementsEqual([13, 10]) { body = body.dropLast(2) }
            else if let last = body.last, Self.endsLine(last) { body = body.dropLast() }
            else { throw BarenError("Missing PDF object line ending") }
            let suffix = "endobj".utf8
            guard body.suffix(suffix.count).elementsEqual(suffix) else {
                throw BarenError("Missing PDF object terminator")
            }
            body = body.dropLast(suffix.count)
            guard let last = body.last, PDFByteReader.space(last) || last == 62 || last == 93 else {
                throw BarenError("Missing PDF object delimiter")
            }
            result[entry.id] = body
        }
        objects = result
    }

    private static func endsLine(_ byte: UInt8) -> Bool { byte == 10 || byte == 13 }
}

private extension PDFByteReader {
    // A stream's opening EOL must contain LF. A bare CR is ambiguous
    // with a CRLF followed by binary data (ISO 32000-1, 7.3.8.1).
    mutating func lineEnd(allowCR: Bool = true) throws {
        if bytes.first == 13 {
            bytes.removeFirst()
            if allowCR && bytes.first != 10 { return }
        }
        try literal("\n")
    }

    mutating func entryEnd() throws {
        let end = try take(2)
        guard end.elementsEqual([32, 10]) || end.elementsEqual([32, 13]) || end.elementsEqual([13, 10]) else {
            throw BarenError("Invalid PDF cross-reference entry width")
        }
    }

    mutating func trailer(size: Int) throws -> (Int, Int?) {
        try expect("<<")
        var root: Int?, info: Int?
        var keys: Set = ["/Root", "/Info", "/Size", "/ID"]
        while !(try consume(">>")) {
            guard let key = keys.remove(try token()) else {
                throw BarenError("Unsupported or duplicate PDF trailer field")
            }
            switch key {
            case "/Root": root = try reference()
            case "/Info": info = try reference()
            case "/Size":
                guard try unsigned() == size else { throw BarenError("Inconsistent PDF trailer size") }
            default:
                // A pair of 16-byte hex identifiers. They belong to the
                // source file and are not copied to the importing document.
                try expect("[")
                for _ in 0..<2 {
                    skipSpace()
                    try literal("<")
                    guard try take(32).allSatisfy({ (48...57).contains($0) || (65...70).contains($0)
                                                      || (97...102).contains($0) }) else {
                        throw BarenError("Invalid PDF file identifier")
                    }
                    try literal(">")
                }
                try expect("]")
            }
        }
        try finish()
        guard !keys.contains("/Size"), let root, (1..<size).contains(root), info != root,
              info.map({ (1..<size).contains($0) }) ?? true else {
            throw BarenError("Invalid PDF trailer size, root or info reference")
        }
        return (root, info)
    }
}
