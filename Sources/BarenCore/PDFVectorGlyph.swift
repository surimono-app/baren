/// Renamed TeX Gyre outlines and geometric markers. The font selected by the figure determines
/// advances in thousandths of an em even when the outline has a different
/// design width (Symbol). See Notices/PDFVector.md.
struct PDFVectorGlyph {
    struct Segment {
        let kind: PagePath.Segment.Kind
        let points: [Double]
    }
    let advance: Int
    let segments: [Segment]

    private static let sans = decode(PDFVectorFontData.helvetica)
    private static let bold = decode(PDFVectorFontData.helveticaBold)
    private static let oblique = decode(PDFVectorFontData.helveticaOblique)
    private static let boldOblique = decode(PDFVectorFontData.helveticaBoldOblique)
    private static let markers = decode(PDFVectorFontData.dingbats)
    private static let serif = decode(PDFVectorFontData.times)
    private static let symbols = decode(PDFVectorFontData.symbol)

    static func find(_ code: UInt8, in font: PDFVectorPage.Font) throws -> PDFVectorGlyph {
        let glyph: PDFVectorGlyph?
        switch font {
        case .helvetica: glyph = sans[code]
        case .helveticaBold: glyph = bold[code]
        case .helveticaOblique: glyph = oblique[code]
        case .helveticaBoldOblique: glyph = boldOblique[code]
        case .dingbats: glyph = markers[code]
        case .times: glyph = serif[code]
        case .symbol: glyph = symbols[code]
        }
        guard let glyph else { throw BarenError("Unsupported PDF figure font slot \(code) in \(font.rawValue)") }
        return glyph
    }

    private static func decode(_ source: String) -> [UInt8: PDFVectorGlyph] {
        var glyphs: [UInt8: PDFVectorGlyph] = [:]
        for line in source.split(separator: "\n") {
            var fields = line.split(separator: " ").makeIterator()
            guard let code = fields.next().flatMap({ UInt8($0) }),
                  let advance = fields.next().flatMap({ Int($0) }), advance > 0,
                  let width = fields.next().flatMap({ Int($0) }), width > 0, glyphs[code] == nil else { return [:] }
            var segments: [Segment] = []
            while let op = fields.next() {
                let kind: PagePath.Segment.Kind, count: Int
                switch op {
                case "m": (kind, count) = (.move, 2)
                case "l": (kind, count) = (.line, 2)
                case "c": (kind, count) = (.curve, 6)
                case "h": (kind, count) = (.close, 0)
                default: return [:]
                }
                var points: [Double] = []
                for index in 0..<count {
                    guard let value = fields.next().flatMap({ Double($0) }), value.isFinite else { return [:] }
                    points.append(index.isMultiple(of: 2) ? value * Double(advance) / Double(width) : value)
                }
                segments.append(Segment(kind: kind, points: points))
            }
            guard segments.isEmpty == (code == 32) else { return [:] }
            glyphs[code] = PDFVectorGlyph(advance: advance, segments: segments)
        }
        return glyphs
    }
}
