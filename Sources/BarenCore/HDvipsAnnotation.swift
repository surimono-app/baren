// Internal links and literal URI actions emitted by the hdvips driver. Resolve the destination
// name after every page is shipped, but the H.B rectangle on this page.
struct HDvipsAnnotation: Codable, Equatable, Sendable {
    enum Highlight: String, Codable, Sendable {
        case none = "N", invert = "I", outline = "O", push = "P"
    }

    let nameHex: String
    let uri: String?
    let color: [Float]
    let borderWidth: Float
    let highlight: Highlight

    // Keep URI actions literal on all hosts, including WASI. Do not repair
    // or percent-encode an address differently for DVI, HTML and PDF.
    static func acceptsURI(_ value: String) -> Bool {
        let bytes = value.utf8
        guard !bytes.isEmpty, bytes.count <= 1024, bytes.allSatisfy({ (33...126).contains($0) }) else { return false }
        func alnum(_ b: UInt8) -> Bool {
            (65...90).contains(b) || (97...122).contains(b) || (48...57).contains(b)
        }
        func host(_ name: Substring) -> Bool {
            guard !name.isEmpty, name.utf8.count <= 253 else { return false }
            // Numeric final labels can give browsers an alternative IPv4
            // interpretation. This protocol accepts DNS-style names only.
            let labels = name.split(separator: ".", omittingEmptySubsequences: false)
            guard let suffix = labels.last, !suffix.allSatisfy({ $0.isNumber }),
                  !(suffix.lowercased().hasPrefix("0x") && suffix.dropFirst(2).allSatisfy({ $0.isHexDigit })) else { return false }
            return labels.allSatisfy { label in
                let part = label.utf8
                guard let first = part.first, let last = part.last, part.count <= 63 else { return false }
                return alnum(first) && alnum(last) && part.allSatisfy { alnum($0) || $0 == 45 }
            }
        }
        let lower = value.lowercased()
        if lower.hasPrefix("mailto:") {
            let pair = value.dropFirst(7).split(separator: "@", omittingEmptySubsequences: false)
            guard pair.count == 2, !pair[0].isEmpty, pair[0].utf8.count <= 64, host(pair[1]),
                  !pair[0].hasPrefix("."), !pair[0].hasSuffix("."), !pair[0].contains("..") else { return false }
            return pair[0].utf8.allSatisfy { alnum($0) || "._+-".utf8.contains($0) }
        }
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else { return false }
        let rest = value.dropFirst(lower.hasPrefix("https:") ? 8 : 7)
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard let first = parts.first, parts.count <= 2, host(first) else { return false }
        if parts.count == 2 {
            guard parts[1].count <= 5, parts[1].utf8.allSatisfy({ (48...57).contains($0) }),
                  let port = UInt16(parts[1]), port > 0 else { return false }
        }
        var path = rest.dropFirst(authority.count).utf8.makeIterator()
        while let c = path.next() {
            if c == 37 {
                guard let a = path.next(), let b = path.next(),
                      let byte = UInt8(String(decoding: [a, b], as: UTF8.self), radix: 16),
                      byte >= 32, byte != 127, byte != 92 else { return false }
            } else if !alnum(c) && !"-._~:/?#@!$&'()*+,;=".utf8.contains(c) { return false }
        }
        return true
    }

    func checkedDestination() throws -> HyperrefDestinationName? {
        guard color.count == 3, color.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              borderWidth.isFinite, (0...32).contains(borderWidth) else {
            throw BarenError("Invalid hdvips link annotation")
        }
        if let uri {
            guard nameHex.isEmpty, Self.acceptsURI(uri) else { throw BarenError("Invalid hdvips URI action") }
            return nil
        }
        let name = try HyperrefDestinationName(hex: nameHex)
        guard !name.bytes.isEmpty, !name.bytes.contains(0) else { throw BarenError("Invalid hdvips link annotation") }
        return name
    }

    func payload() throws -> String {
        let name = try checkedDestination()
        let rgb = color.map(DocumentView.dviDecimal).joined(separator: " ")
        let width = DocumentView.dviDecimal(borderWidth)
        let start = "ps:SDict begin [/Color [" + rgb + "]/H /" + highlight.rawValue +
            "/Border [0 0 " + width + "]BorderArrayPatch"
        if let uri {
            let address = try HyperrefStringBytes(Array(uri.utf8))
            return start + "/Action <</Subtype/URI/URI(" + address.octal + ")>>/Subtype /Link H.B /ANN pdfmark end"
        }
        guard let name else { throw BarenError("Missing hdvips link target") }
        return start + "/Subtype /Link/Dest (" + name.octal + ") cvn H.B /ANN pdfmark end"
    }

    static func parse(_ text: String) throws -> Self? {
        guard text.contains("/ANN"), text.contains("H.B") else { return nil }
        let raw = text.utf8.drop(while: { [UInt8(0), 9, 10, 12, 13, 32].contains($0) })
        guard raw.starts(with: "ps:SDict".utf8) else { return nil }
        typealias Token = HyperrefPositionTokens.Token
        let error = BarenError("Unsupported hdvips link annotation")
        var reader = HyperrefPositionTokens(bytes: Array(raw), allowDictionary: true)
        func atom(_ s: String) -> Token { .atom(Array(s.utf8)) }
        func name(_ s: String) -> Token { .name(Array(s.utf8)) }
        guard try reader.next() == atom("ps:SDict"), try reader.next() == atom("begin"),
              try reader.next() == .delimiter(91) else { return nil }
        guard reader.bytes.count <= 8192 else { throw error }
        // Match a real H.B operator. An existing DEST may contain the
        // strings "/ANN" and "H.B" as bytes, in either field order.
        var lookahead = reader, usesRectangle = false
        while let next = try lookahead.next() {
            if next == atom("H.B") { usesRectangle = true; break }
        }
        guard usesRectangle else { return nil }
        func expect(_ token: Token) throws {
            guard try reader.next() == token else { throw error }
        }
        func number() throws -> Float {
            guard let token = try reader.next() else { throw error }
            return try HyperrefPositionTokens.number(token)
        }
        // The driver orders fields differently for direct references and
        // ToC entries. Require each field exactly once, with literal data.
        var target: String?, uri: String?, rgb: [Float]?, width: Float?, highlight: Highlight?
        var link = false
        for _ in 0..<5 {
            let field = try reader.next()
            if field == name("Dest"), target == nil {
                guard case .string(let bytes) = try reader.next() else { throw error }
                target = try HyperrefDestinationName(bytes).hex
                try expect(atom("cvn"))
            } else if field == name("Action"), target == nil {
                // Only the literal URI dictionary. Extra actions or /IsMap
                // change the link semantics and must not be dropped.
                try expect(.openDictionary)
                try expect(name("Subtype"))
                try expect(name("URI"))
                try expect(name("URI"))
                guard case .string(let bytes) = try reader.next(), bytes.count <= 1024 else { throw error }
                try expect(.closeDictionary)
                uri = String(decoding: bytes, as: UTF8.self)
                target = ""
            } else if field == name("Color"), rgb == nil {
                try expect(.delimiter(91))
                rgb = try [number(), number(), number()]
                try expect(.delimiter(93))
            } else if field == name("Border"), width == nil {
                try expect(.delimiter(91))
                guard try number() == 0, try number() == 0 else { throw error }
                width = try number()
                try expect(.delimiter(93))
                try expect(atom("BorderArrayPatch"))
            } else if field == name("H"), highlight == nil {
                guard case .name(let key) = try reader.next(), key.count == 1,
                      let value = Highlight(rawValue: String(decoding: key, as: UTF8.self)) else { throw error }
                highlight = value
            } else if field == name("Subtype"), !link {
                try expect(name("Link"))
                link = true
            } else { throw error }
        }
        try expect(atom("H.B"))
        try expect(name("ANN"))
        try expect(atom("pdfmark"))
        try expect(atom("end"))
        guard try reader.next() == nil, link, let target, let rgb, let width, let highlight else { throw error }
        let annotation = Self(nameHex: target, uri: uri, color: rgb, borderWidth: width, highlight: highlight)
        _ = try annotation.checkedDestination()
        return annotation
    }
}

/// One physical hit area, in PDF big points from the sheet's lower left.
/// Its style and byte destination come from the corresponding shipped mark.
public struct DVIHyperrefLink: Codable, Equatable, Sendable {
    /// Empty for an external URI. An internal link has a nonempty byte name and no URI.
    public let nameHex: String
    public let uri: String?
    public let page: Int
    public let leftBP, bottomBP, rightBP, topBP: Double
    /// A literal named annotation emitted by hyperref without a matching
    /// shipped destination. It has no interactive target in the preview.
    public internal(set) var unresolved: Bool? = nil

    init(_ annotation: HDvipsAnnotation, state: HyperrefPositionState,
         geometry: Dvips600PageGeometry, page: Int) throws {
        guard state.activePage == page, let x0 = state.lowerLeftX, let y0 = state.lowerLeftY,
              let x1 = state.upperRightX, let y1 = state.upperRightY else {
            throw BarenError("Uninitialized hdvips link rectangle (H.B)")
        }
        // H.B is transformed by the page matrix. H.V instead reports TeX
        // points with a nominal one-inch origin, so the two paths differ.
        func x(_ v: Float) -> Double {
            DocumentView.normalizedNumber((v * geometry.scale.x + geometry.translation.x) / 10)
        }
        func y(_ v: Float) -> Double {
            DocumentView.normalizedNumber((v * geometry.scale.y + geometry.translation.y) / 10)
        }
        leftBP = x(x0)
        rightBP = x(x1)
        bottomBP = y(y0)
        topBP = y(y1)
        guard leftBP < rightBP, bottomBP < topBP else { throw BarenError("Invalid hdvips link rectangle") }
        nameHex = annotation.nameHex
        uri = annotation.uri
        self.page = page
    }
}
