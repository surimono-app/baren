/// A range of page labels in the printed PDF. A viewer uses it to name the
/// pages, for example i, ii, 1, 2. It has no effect on the drawn page.
public struct PDFPageLabel: Codable, Equatable, Sendable {
    /// The number styles of a PDF file, stored under their PDF names.
    public enum Style: String, Codable, Sendable {
        case decimal = "D", roman = "r", upperRoman = "R", alpha = "a", upperAlpha = "A"
        /// No number. Every page of the range has only the prefix, or an
        /// empty label if there is no prefix.
        case prefixOnly = "blank"
    }

    /// Zero-based physical page that starts the range. The next entry ends it.
    public let index: Int
    public let style: Style
    /// Number of the first page. Always 1 for ``Style/prefixOnly``.
    public let start: Int
    /// Bytes of the PDF string before the number, as lowercase hexadecimal
    /// digits. They are ASCII text, or UTF-16BE with a byte order mark.
    /// Absent if there is no prefix.
    public let prefixHex: String?

    // A document has at most this many physical pages.
    static let maximumCount = 4096
    // All prefixes together. It is the byte limit of one expanded PDF string.
    static let maximumPrefixBytes = 1_048_576

    init(index: Int, style: Style, start: Int, prefixHex: String? = nil) {
        self.index = index
        self.style = style
        self.start = start
        self.prefixHex = prefixHex
    }

    /// Rejects a malformed row, an unknown field and a null prefix. The order
    /// of the rows and the page count are checked at export.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guard try decoder.container(keyedBy: FieldName.self).allKeys.allSatisfy({
            CodingKeys(stringValue: $0.stringValue) != nil
        }) else { throw BarenError("Invalid PDF page labels") }
        index = try fields.decode(Int.self, forKey: .index)
        style = try fields.decode(Style.self, forKey: .style)
        start = try fields.decode(Int.self, forKey: .start)
        prefixHex = fields.contains(.prefixHex) ? try fields.decode(String.self, forKey: .prefixHex) : nil
        try checkRow()
    }

    private struct FieldName: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private func checkRow() throws {
        guard (0..<65_535).contains(index), (1...2_147_483_647).contains(start), style != .prefixOnly || start == 1,
              prefixHex?.isEmpty != true else { throw BarenError("Invalid PDF page labels") }
        if let prefixHex { _ = try HDvipsDocumentInfo.checkedText(prefixHex) }
    }

    static func check(_ entries: [Self]) throws {
        let error = BarenError("Invalid PDF page labels")
        guard entries.first?.index == 0, entries.count <= maximumCount else { throw error }
        var previous = -1, size = 0
        for row in entries {
            size += (row.prefixHex?.utf8.count ?? 0) / 2
            guard row.index > previous, size <= maximumPrefixBytes else { throw error }
            try row.checkRow()
            previous = row.index
        }
    }

    /// The dictionary in hyperref's order: prefix, style and first number.
    func declaration() throws -> String {
        var fields = ""
        if let prefixHex { fields += "/P(" + (try HyperrefStringBytes(hex: prefixHex)).octal + ")" }
        if style != .prefixOnly { fields += "/S/" + style.rawValue } else if prefixHex == nil { fields = "/P()" }
        if start != 1 { fields += " /St " + String(start) }
        return String(index) + "<<" + fields + ">>"
    }

    /// Reads the value of a PageLabels key: `<</Nums[0<</S/r>> …]>>`. Kids,
    /// Limits, unknown keys and repeated keys have no representation here.
    /// `ordered` is the finite form of the dvips route, which only accepts
    /// the order that hyperref writes: P, S, St.
    static func read(_ reader: inout HyperrefPositionTokens, ordered: Bool) throws -> [Self] {
        let error = BarenError("Unsupported PDF page labels")
        func name(_ s: String) -> HyperrefPositionTokens.Token { .name(Array(s.utf8)) }
        func integer(_ token: HyperrefPositionTokens.Token?) throws -> Int {
            guard case .atom(let digits)? = token, (1...11).contains(digits.count),
                  digits.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(String(decoding: digits, as: UTF8.self)) else { throw error }
            return value
        }
        guard try reader.next() == .openDictionary, try reader.next() == name("Nums"),
              try reader.next() == .delimiter(91) else { throw error }
        var entries: [Self] = [], size = 0
        while let token = try reader.next(), token != .delimiter(93) {
            guard entries.count < maximumCount else { throw error }
            if entries.count.isMultiple(of: 1024) { try JobDeadline.check() }
            let index = try integer(token)
            guard try reader.next() == .openDictionary else { throw error }
            var style: Style?, start: Int?, prefix: HyperrefStringBytes?
            while let key = try reader.next(), key != .closeDictionary {
                if key == name("P"), prefix == nil, !ordered || (style == nil && start == nil) {
                    guard case .string(let bytes)? = try reader.next() else { throw error }
                    size += bytes.count
                    guard size <= maximumPrefixBytes else { throw error }
                    prefix = try HyperrefStringBytes(bytes)
                } else if key == name("S"), style == nil, !ordered || start == nil {
                    guard case .name(let code)? = try reader.next(), code.count == 1,
                          let value = Style(rawValue: String(decoding: code, as: UTF8.self)) else { throw error }
                    style = value
                } else if key == name("St"), start == nil {
                    start = try integer(reader.next())
                } else { throw error }
            }
            // An empty prefix is hyperref's spelling of a page without a label.
            guard style != nil ? prefix?.bytes.isEmpty != true : prefix != nil && start == nil else { throw error }
            let hex = prefix.flatMap { $0.bytes.isEmpty ? nil : $0.hex }
            entries.append(Self(index: index, style: style ?? .prefixOnly, start: start ?? 1, prefixHex: hex))
        }
        // The loops also stop at the end of input. This token is then missing.
        guard try reader.next() == .closeDictionary else { throw error }
        try check(entries)
        return entries
    }

    /// Reads the first top-level PageLabels entry of a catalog. Its key stays
    /// in the text, so the scanner of the other entries accepts it only where
    /// it expects a key. The entry can hold any PDF string, as raw bytes too.
    static func take(from bytes: [UInt8]) throws -> (labels: [Self], rest: String)? {
        var reader = HyperrefPositionTokens(bytes: bytes, allowDictionary: true)
        var depth = 0, count = 0
        while let token = try reader.next() {
            count += 1
            if count.isMultiple(of: 1024) { try JobDeadline.check() }
            switch token {
            case .openDictionary, .delimiter(91): depth += 1
            case .closeDictionary, .delimiter(93): depth -= 1
            case .name(let key) where depth == 0 && key.elementsEqual("PageLabels".utf8):
                let end = reader.cursor
                let labels = try read(&reader, ordered: false)
                return (labels, String(decoding: bytes[..<end] + [32] + bytes[reader.cursor...], as: UTF8.self))
            default: break
            }
        }
        return nil
    }
}
