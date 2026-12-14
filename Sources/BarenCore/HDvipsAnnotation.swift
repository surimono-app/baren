// Internal PDF links emitted by the hdvips driver. Resolve the destination
// name after every page is shipped, but the H.B rectangle on this page.
struct HDvipsAnnotation: Codable, Equatable, Sendable {
    enum Highlight: String, Codable, Sendable {
        case none = "N", invert = "I", outline = "O", push = "P"
    }

    let nameHex: String
    let color: [Float]
    let borderWidth: Float
    let highlight: Highlight

    func checkedName() throws -> HyperrefDestinationName {
        let name = try HyperrefDestinationName(hex: nameHex)
        guard !name.bytes.isEmpty, !name.bytes.contains(0),
              color.count == 3, color.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              borderWidth.isFinite, (0...32).contains(borderWidth) else {
            throw BarenError("Invalid hdvips link annotation")
        }
        return name
    }

    func payload() throws -> String {
        let name = try checkedName()
        let rgb = color.map(DocumentView.dviDecimal).joined(separator: " ")
        let width = DocumentView.dviDecimal(borderWidth)
        return "ps:SDict begin [/Color [" + rgb + "]/H /" + highlight.rawValue +
            "/Border [0 0 " + width + "]BorderArrayPatch/Subtype /Link/Dest (" +
            name.octal + ") cvn H.B /ANN pdfmark end"
    }

    static func parse(_ text: String) throws -> Self? {
        guard text.contains("/ANN"), text.contains("H.B") else { return nil }
        let raw = text.utf8.drop(while: { [UInt8(0), 9, 10, 12, 13, 32].contains($0) })
        guard raw.starts(with: "ps:SDict".utf8) else { return nil }
        typealias Token = HyperrefPositionTokens.Token
        let error = BarenError("Unsupported hdvips link annotation")
        var reader = HyperrefPositionTokens(bytes: Array(raw))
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
        var target: String?, rgb: [Float]?, width: Float?, highlight: Highlight?
        var link = false
        for _ in 0..<5 {
            let field = try reader.next()
            if field == name("Dest"), target == nil {
                guard case .string(let bytes) = try reader.next() else { throw error }
                target = try HyperrefDestinationName(bytes).hex
                try expect(atom("cvn"))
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
        let annotation = Self(nameHex: target, color: rgb, borderWidth: width, highlight: highlight)
        _ = try annotation.checkedName()
        return annotation
    }
}

/// One physical hit area, in PDF big points from the sheet's lower left.
/// Its style and byte destination come from the corresponding shipped mark.
public struct DVIHyperrefLink: Codable, Equatable, Sendable {
    public let nameHex: String
    public let page: Int
    public let leftBP, bottomBP, rightBP, topBP: Double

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
        self.page = page
    }
}
