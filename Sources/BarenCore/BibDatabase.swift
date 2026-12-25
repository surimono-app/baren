// As in BibTeX, bytes above 127 are ordinary characters of keys, names and
// fields. Only ASCII letters fold when names are compared (upBibTeX also folds
// others, but then é and É cannot be two keys). TeX spelling and grouping
// inside a field are preserved for the bibliography style.
struct BibRecord {
    let key: String
    let type: String
    var fields: [String: String]
}

struct BibDatabase {
    var records: [BibRecord] = []
    var macros: [String: String]
    var preamble = ""
    var warnings: [String] = []
    private var keys: Set<[UInt8]> = []
    private var storedBytes = 0

    init(macros: [String: String]) { self.macros = macros }

    mutating func read(_ text: String, filename: String) throws {
        var input = try BibCursor(text, filename: filename)
        while input.seek(64) {
            let kind = try BibCharacters.lower(input.identifier())
            input.space()
            if kind == "comment" { continue } // BibTeX resumes scanning at the next @.
            guard let opening = input.take(), opening == 123 || opening == 40 else {
                throw input.error("Expected { or ( after @" + kind)
            }
            let closing: UInt8 = opening == 123 ? 125 : 41
            input.space()
            switch kind {
            case "string":
                let key = try BibCharacters.lower(input.identifier())
                try input.expect(61)
                macros[key] = try value(&input)
            case "preamble":
                preamble += try value(&input)
            default:
                let key = try input.citationKey(closing: closing)
                guard keys.insert(BibCharacters.key(key)).inserted else { throw input.error("Repeated bibliography key " + key) }
                var fields: [String: String] = [:]
                input.space()
                while input.consume(44) {
                    input.space()
                    if input.peek == closing { break }
                    guard fields.count < 512 else { throw input.error("Bibliography field count limit exceeded") }
                    let field = try BibCharacters.lower(input.identifier())
                    try input.expect(61)
                    var contents = try value(&input).utf8[...]
                    if contents.first == 32 { contents = contents.dropFirst() }
                    if contents.last == 32 { contents = contents.dropLast() }
                    guard fields.updateValue(String(Substring(contents)), forKey: field) == nil else { throw input.error("Repeated field " + field) }
                }
                guard records.count < 32_768 else { throw input.error("Bibliography entry limit exceeded") }
                records.append(BibRecord(key: key, type: kind, fields: fields))
            }
            try input.expect(closing)
            // BibTeX begins its next record search on the next physical line.
            while let byte = input.take(), byte != 10 && byte != 13 {}
        }
    }

    private mutating func value(_ input: inout BibCursor) throws -> String {
        var result = ""
        repeat {
            input.space()
            let part: String
            if input.consume(123) { part = try input.field(until: 125) }
            else if input.consume(34) { part = try input.field(until: 34) }
            else {
                let word = try input.identifier()
                if word.utf8.allSatisfy({ (48...57).contains($0) }) { part = word }
                else if let defined = macros[BibCharacters.lower(word)] { part = defined }
                else {
                    guard warnings.count < 8192 else { throw input.error("Bibliography warning limit exceeded") }
                    warnings.append("\(input.filename):\(input.line): undefined string \(word)")
                    part = ""
                }
            }
            guard result.utf8.count + part.utf8.count <= ProjectInputs.fileLimit else { throw input.error("Bibliography field limit exceeded") }
            if result.utf8.last == 32 && part.utf8.first == 32 { result += Substring(part.utf8.dropFirst()) }
            else { result += part }
            input.space()
        } while input.consume(35)
        storedBytes += result.utf8.count
        guard storedBytes <= ProjectInputs.jobLimit else { throw input.error("Expanded bibliography database exceeds the job limit") }
        return result
    }
}

struct BibCursor {
    let bytes: [UInt8]
    let filename: String
    var index = 0
    var line = 1

    init(_ source: String, filename: String) throws {
        guard source.utf8.count <= ProjectInputs.fileLimit, !source.utf8.contains(0) else {
            throw BarenError(filename + ": expected a BibTeX input of at most 1 MiB without null bytes")
        }
        // A byte order mark would become part of the first command of a style.
        var bytes = Array(source.utf8)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        self.bytes = bytes
        self.filename = filename
    }

    var peek: UInt8? { index < bytes.count ? bytes[index] : nil }
    func error(_ reason: String) -> BarenError { BarenError("\(filename):\(line): \(reason)") }

    @discardableResult mutating func take() -> UInt8? {
        guard let byte = peek else { return nil }
        index += 1
        if byte == 10 { line += 1 }
        return byte
    }

    mutating func consume(_ byte: UInt8) -> Bool {
        guard peek == byte else { return false }
        take()
        return true
    }

    mutating func expect(_ byte: UInt8) throws {
        space()
        guard consume(byte) else { throw error("Expected " + String(decoding: [byte], as: UTF8.self)) }
    }

    mutating func seek(_ byte: UInt8) -> Bool {
        while let next = take() { if next == byte { return true } }
        return false
    }

    mutating func space() {
        while let byte = peek, byte <= 32 { take() }
    }

    mutating func identifier() throws -> String {
        space()
        let start = index
        while let byte = peek, byte > 32, ![34,35,37,39,40,41,44,61,123,125].contains(byte) { take() }
        guard index > start else { throw error("Expected bibliography identifier") }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    mutating func citationKey(closing: UInt8) throws -> String {
        let start = index
        while let byte = peek, byte > 32, byte != 44, !(closing == 125 && byte == 125) { take() }
        guard index > start else { throw error("Expected a bibliography entry key") }
        return String(decoding: bytes[start..<index], as: UTF8.self)
    }

    mutating func field(until end: UInt8) throws -> String {
        var result: [UInt8] = []
        var nesting = 0
        while let byte = take() {
            if byte == end && nesting == 0 { return String(decoding: result, as: UTF8.self) }
            if byte == 123 { nesting += 1 }
            if byte == 125 {
                guard nesting > 0 else { throw error("Unbalanced bibliography field") }
                nesting -= 1
            }
            if byte <= 32 {
                result.append(32)
                space()
            } else { result.append(byte) }
        }
        throw error("Unclosed bibliography field")
    }
}
