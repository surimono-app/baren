// Finite hdvips position instructions for the latex / DVI route and the
// standard profile when the document selects this hyperref driver.
// Parse into data when packing material. Prolog lifetime and driver coordinates
// are resolved only for the shipped document after the final Reader transform.

typealias HyperrefDestinationName = HyperrefStringBytes

struct HyperrefStringBytes: Hashable, Sendable {
    let bytes: [UInt8]

    init(_ bytes: [UInt8]) throws {
        guard bytes.count <= 1024 else {
            throw BarenError("Hyperref destination name exceeds the finite byte limit")
        }
        self.bytes = bytes
    }

    // Common, unambiguous subset of PDFDocEncoding and UTF-8, or a
    // well-formed UTF-16BE string with the PDF byte order mark.
    var documentText: String? {
        if bytes.starts(with: [0xfe, 0xff]) {
            guard bytes.count > 2, bytes.count.isMultiple(of: 2) else { return nil }
            let units = stride(from: 2, to: bytes.count, by: 2).map {
                UInt16(bytes[$0]) << 8 | UInt16(bytes[$0 + 1])
            }
            guard units.allSatisfy({ $0 >= 32 && $0 != 127 }),
                  String(decoding: units, as: UTF16.self).utf16.elementsEqual(units) else { return nil }
            return String(decoding: units, as: UTF16.self)
        } else if !bytes.allSatisfy({ (32...126).contains($0) }) {
            return nil
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

enum HyperrefPositionCommand: Equatable, Sendable {
    case start
    case anchor(baseline: Float)
    case line(baseline: Float)
    case rectangle
    case border(Float)
    case destination(HyperrefDestinationName)

    // Only literal operands are accepted. Names stay bytes through octal
    // escapes; they are not interpreted as HTML IDs or Unicode-normalized.
    static func parse(_ payload: String) throws -> Self? {
        let bytes = Array(payload.utf8)
        guard bytes.drop(while: { [UInt8(0), 9, 10, 12, 13, 32].contains($0) })
            .starts(with: "ps:SDict".utf8) else { return nil }
        var reader = HyperrefPositionTokens(bytes: bytes)
        guard try reader.next() == .atom(Array("ps:SDict".utf8)) else { return nil }
        guard try reader.next() == .atom(Array("begin".utf8)) else { return nil }
        guard payload.contains("H.") || payload.contains("/HyperBorder") || payload.contains("/DEST") else { return nil }
        guard bytes.count <= 8192 else { throw BarenError("Hyperref position payload limit exceeded") }
        var tokens: [HyperrefPositionTokens.Token] = []
        while let token = try reader.next() {
            guard tokens.count < 64 else { throw BarenError("Hyperref position token limit exceeded") }
            tokens.append(token)
        }
        func atom(_ value: String) -> HyperrefPositionTokens.Token { .atom(Array(value.utf8)) }
        func fail() -> BarenError { BarenError("Unsupported literal hyperref position instruction") }
        guard tokens.last == atom("end") else { throw fail() }
        tokens.removeLast()
        if tokens == [atom("H.S")] { return .start }
        if tokens == [atom("H.R")] { return .rectangle }
        if tokens.count == 2, tokens[1] == atom("H.L") {
            return .line(baseline: try HyperrefPositionTokens.number(tokens[0]))
        }
        if tokens.count == 2, tokens[1] == atom("H.A") {
            return .anchor(baseline: try HyperrefPositionTokens.number(tokens[0]))
        }
        if tokens.first == .name(Array("HyperBorder".utf8)) {
            guard tokens.count == 6, tokens[1] == .delimiter(123),
                  tokens[3] == atom("PDFToDvips"), tokens[4] == .delimiter(125),
                  tokens[5] == atom("def") else { throw fail() }
            return .border(try HyperrefPositionTokens.number(tokens[2]))
        }
        guard tokens.first == .delimiter(91), tokens.contains(.name(Array("DEST".utf8))) else {
            if tokens.contains(where: { token in
                switch token {
                case .atom(let value): return ["H.S", "H.A", "H.R", "H.V", "H.L", "H.B"].contains(String(decoding: value, as: UTF8.self))
                default: return false
                }
            }) { throw fail() }
            return nil
        }
        guard tokens.suffix(2) == [.name(Array("DEST".utf8)), atom("pdfmark")] else { throw fail() }
        let fields = Array(tokens.dropFirst().dropLast(2))
        var index = 0, name: HyperrefDestinationName?, sawView = false
        while index < fields.count {
            let field = fields[index]; index += 1
            if field == .name(Array("View".utf8)), !sawView {
                guard index + 4 <= fields.count,
                      Array(fields[index..<index + 4]) == [.delimiter(91), .name(Array("XYZ".utf8)), atom("H.V"), .delimiter(93)] else { throw fail() }
                sawView = true; index += 4
            } else if field == .name(Array("Dest".utf8)), name == nil {
                guard index < fields.count else { throw fail() }
                switch fields[index] {
                case .string(let value):
                    name = try HyperrefDestinationName(value); index += 1
                    if index < fields.count, fields[index] == atom("cvn") { index += 1 }
                case .name(let value): name = try HyperrefDestinationName(value); index += 1
                default: throw fail()
                }
            } else { throw fail() }
        }
        guard sawView, let name else { throw fail() }
        return .destination(name)
    }
}

// Only the fixed pdfmark.def document-information record is supported.
// The driver fixes Producer. A class may supply its own Creator. Preserve
// the variable fields as text bytes, never as an executable PostScript tail.
struct HDvipsDocumentInfo: Codable, Equatable, Sendable {
    let titleHex, subjectHex, authorHex, keywordsHex: String
    // Absence is the original driver default, including in older documents.
    let creatorHex: String?
    private static let driverCreator = "LaTeX with hyperref"
    private static let payloadLimit = 17_408

    static func parse(_ payload: String) throws -> Self {
        let error = BarenError("Unsupported hdvips document information")
        guard payload.utf8.count <= payloadLimit else { throw error }
        var scanner = HyperrefPositionTokens(bytes: Array(payload.utf8))
        func expect(_ token: HyperrefPositionTokens.Token) throws {
            guard try scanner.next() == token else { throw error }
        }
        func field(_ name: String) throws -> [UInt8] {
            try expect(.name(Array(name.utf8)))
            guard case .string(let bytes) = try scanner.next() else { throw error }
            return bytes
        }
        try expect(.atom(Array("ps:SDict".utf8)))
        try expect(.atom(Array("begin".utf8)))
        try expect(.delimiter(91))
        guard try field("Producer") == Array("dvips + Distiller".utf8) else { throw error }
        let title = try field("Title"), subject = try field("Subject")
        let creator = try field("Creator")
        let author = try field("Author"), keywords = try field("Keywords")
        try expect(.name(Array("DOCINFO".utf8)))
        try expect(.atom(Array("pdfmark".utf8)))
        try expect(.atom(Array("end".utf8)))
        guard try scanner.next() == nil else { throw error }
        let info = try Self(titleHex: HyperrefStringBytes(title).hex, subjectHex: HyperrefStringBytes(subject).hex,
                            authorHex: HyperrefStringBytes(author).hex, keywordsHex: HyperrefStringBytes(keywords).hex,
                            creatorHex: creator.elementsEqual(driverCreator.utf8) ? nil : HyperrefStringBytes(creator).hex)
        // The canonical octal spelling can be longer than the input.
        _ = try info.payload()
        return info
    }

    // Printable ASCII is the common subset of PDFDocEncoding and UTF-8.
    // Preserve non-ASCII text only when the package emitted a UTF-16BE BOM.
    private func checkedFields() throws -> [HyperrefStringBytes] {
        let error = BarenError("Invalid hdvips document text")
        let values = [titleHex, subjectHex, authorHex, keywordsHex]
        guard creatorHex != nil || values.contains(where: { !$0.isEmpty }) else { throw error }
        return try values.map(Self.checkedText)
    }

    static func checkedText(_ hex: String) throws -> HyperrefStringBytes {
        let value = try HyperrefStringBytes(hex: hex)
        guard value.documentText != nil else { throw BarenError("Invalid hdvips document text") }
        return value
    }

    func payload() throws -> String {
        let fields = try checkedFields().map(\.octal)
        let creator: String
        if let creatorHex {
            let value = try Self.checkedText(creatorHex)
            guard !value.bytes.elementsEqual(Self.driverCreator.utf8) else {
                throw BarenError("Noncanonical hdvips document creator")
            }
            creator = value.octal
        } else {
            creator = Self.driverCreator
        }
        let payload = "ps:SDict begin [/Producer (dvips + Distiller)/Title (" + fields[0] +
            ")/Subject (" + fields[1] + ")/Creator (" + creator + ")/Author (" +
            fields[2] + ")/Keywords (" + fields[3] + ") /DOCINFO pdfmark end"
        guard payload.utf8.count <= Self.payloadLimit else { throw BarenError("Oversized hdvips document information") }
        return payload
    }
}

extension HDvipsDocumentInfo {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        titleHex = try values.decode(String.self, forKey: .titleHex)
        subjectHex = try values.decode(String.self, forKey: .subjectHex)
        authorHex = try values.decode(String.self, forKey: .authorHex)
        keywordsHex = try values.decode(String.self, forKey: .keywordsHex)
        creatorHex = values.contains(.creatorHex) ? try values.decode(String.self, forKey: .creatorHex) : nil
        _ = try payload()
    }
}

struct HyperrefPositionTokens {
    enum Token: Equatable {
        case atom([UInt8]), name([UInt8]), string([UInt8]), delimiter(UInt8)
        case openDictionary, closeDictionary
    }
    let bytes: [UInt8]
    var cursor = 0
    var allowDictionary = false

    private func space(_ value: UInt8) -> Bool { [0, 9, 10, 12, 13, 32].contains(value) }
    private func delimiter(_ value: UInt8) -> Bool { space(value) || [40, 41, 60, 62, 91, 93, 123, 125, 47, 37].contains(value) }

    mutating func next() throws -> Token? {
        while cursor < bytes.count, space(bytes[cursor]) { cursor += 1 }
        guard cursor < bytes.count else { return nil }
        let first = bytes[cursor]; cursor += 1
        if [91, 93, 123, 125].contains(first) { return .delimiter(first) }
        if first == 40 { return .string(try string()) }
        if allowDictionary, (first == 60 || first == 62), cursor < bytes.count, bytes[cursor] == first {
            cursor += 1
            return first == 60 ? .openDictionary : .closeDictionary
        }
        if [41, 60, 62, 37].contains(first) {
            throw BarenError("Unsupported PostScript token in hyperref position instruction")
        }
        let begin = first == 47 ? cursor : cursor - 1
        while cursor < bytes.count, !delimiter(bytes[cursor]) { cursor += 1 }
        let value = Array(bytes[begin..<cursor])
        return first == 47 ? .name(value) : .atom(value)
    }

    private mutating func string() throws -> [UInt8] {
        var result: [UInt8] = [], depth = 1
        while cursor < bytes.count {
            var byte = bytes[cursor]; cursor += 1
            if byte == 92 {
                guard cursor < bytes.count else { throw BarenError("Unterminated hyperref destination escape") }
                byte = bytes[cursor]; cursor += 1
                if byte >= 48 && byte <= 55 {
                    var value = Int(byte - 48), count = 1
                    while count < 3, cursor < bytes.count, bytes[cursor] >= 48, bytes[cursor] <= 55 {
                        value = value * 8 + Int(bytes[cursor] - 48); cursor += 1; count += 1
                    }
                    result.append(UInt8(truncatingIfNeeded: value))
                } else if byte == 10 || byte == 13 {
                    if byte == 13, cursor < bytes.count, bytes[cursor] == 10 { cursor += 1 }
                } else {
                    let escape: [UInt8: UInt8] = [110: 10, 114: 13, 116: 9, 98: 8, 102: 12]
                    result.append(escape[byte] ?? byte)
                }
            } else if byte == 40 {
                depth += 1
                guard depth <= 32 else { throw BarenError("Hyperref destination string nesting limit exceeded") }
                result.append(byte)
            } else if byte == 41 {
                depth -= 1
                if depth == 0 { return result }
                result.append(byte)
            } else if byte == 13 {
                if cursor < bytes.count, bytes[cursor] == 10 { cursor += 1 }
                result.append(10)
            } else { result.append(byte) }
            guard result.count <= 1024 else { throw BarenError("Hyperref destination name exceeds the finite byte limit") }
        }
        throw BarenError("Unterminated hyperref destination string")
    }

    static func number(_ token: Token) throws -> Float {
        guard case .atom(let bytes) = token, !bytes.isEmpty, bytes.count <= 64 else {
            throw BarenError("Expected a finite hyperref decimal operand")
        }
        let digits = bytes.first == 43 || bytes.first == 45 ? bytes.dropFirst() : bytes[...]
        guard digits.contains(where: { (48...57).contains($0) }),
              digits.allSatisfy({ $0 == 46 || (48...57).contains($0) }),
              digits.filter({ $0 == 46 }).count <= 1,
              let value = Float(String(decoding: bytes, as: UTF8.self)), value.isFinite,
              abs(value) <= 16_384,
              value != 0 || !digits.contains(where: { (49...57).contains($0) }) else {
            throw BarenError("Hyperref decimal is outside the finite literal domain")
        }
        return value
    }
}

// The caller supplies the already-resolved currentpoint of the pinned 600 dpi
// driver. DVI sp and PDF MediaBox coordinates must never be passed as that point.
// Registers are shared and partially updated, not an anchor nesting stack.
struct HyperrefPositionState: Equatable, Sendable {
    private(set) var activePage: Int?
    private(set) var lowerLeftX: Float?
    private(set) var lowerLeftY: Float?
    private(set) var upperRightX: Float?
    private(set) var upperRightY: Float?
    private(set) var horizontalView: Float?
    private(set) var verticalView: Float?
    private(set) var baselinePoints: Float?
    private(set) var baselineDevice: Float?
    private(set) var borderPoints: Float = 1

    struct Destination: Equatable, Sendable {
        let page: Int
        let xBP: Float
        let yBP: Float
    }

    mutating func apply(_ command: HyperrefPositionCommand,
                        currentPoint: Dvips600PageGeometry.Point,
                        paperHeightBP: Float, page: Int) throws -> Destination? {
        guard currentPoint.x.isFinite, currentPoint.y.isFinite,
              abs(currentPoint.x) <= 16_777_216, abs(currentPoint.y) <= 16_777_216,
              paperHeightBP.isFinite, paperHeightBP > 0, paperHeightBP <= 16_384,
              (1...65_535).contains(page) else {
            throw BarenError("Hyperref position requires a finite shipped page context")
        }
        switch command {
        case .line(let value), .anchor(let value), .border(let value):
            guard value.isFinite, abs(value) <= 16_384 else {
                throw BarenError("Unsupported hyperref decimal operand")
            }
        default: break
        }
        if activePage != page {
            self = Self()
            activePage = page
        }
        func toPDF(_ value: Float) -> Float { (value * Float(72.27)) / 600 }
        func toDevice(_ value: Float) -> Float { (value / Float(72.27)) * 600 }
        let x = currentPoint.x, y = currentPoint.y
        switch command {
        case .start:
            let border = toDevice(borderPoints)
            lowerLeftY = y + border
            horizontalView = toPDF(x) + 72
            lowerLeftX = x - border
        case .anchor(let baseline), .line(let baseline):
            let points = baseline - 2
            let device = toDevice(points)
            baselinePoints = points; baselineDevice = device
            upperRightY = y - device; upperRightX = x
            // H.L only writes the upper corner. H.A also sets the view.
            guard case .anchor = command else { break }
            // Match H.A's operand order; distributing these subtractions
            // changes the binary32 result even for ordinary paper positions.
            verticalView = (paperHeightBP - 72) - (toPDF(y) - points)
        case .rectangle:
            let border = toDevice(borderPoints)
            upperRightY = y - border; upperRightX = x + border
            verticalView = (paperHeightBP - 72) - toPDF(y)
        case .border(let points):
            borderPoints = points
        case .destination:
            guard let horizontalView else { throw BarenError("Uninitialized hyperref horizontal view (pdf@hoff)") }
            guard let verticalView else { throw BarenError("Uninitialized hyperref vertical view (pdf@voff)") }
            return Destination(page: page, xBP: horizontalView, yBP: verticalView)
        }
        return nil
    }
}

// Coordinate registers belong to one page. The name table belongs to the
// document and follows the pinned processor's last-shipped-definition rule.
struct HyperrefDestinationTable: Sendable {
    private(set) var values: [HyperrefDestinationName: HyperrefPositionState.Destination] = [:]

    mutating func record(_ name: HyperrefDestinationName, destination: HyperrefPositionState.Destination) throws {
        guard values[name] != nil || values.count < 65_535 else {
            throw BarenError("Hyperref destination table limit exceeded")
        }
        values[name] = destination
    }
}
