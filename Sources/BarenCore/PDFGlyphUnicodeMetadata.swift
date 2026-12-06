/// Preserve the original hexadecimal spelling instead of converting it into
/// a Swift String of Unicode scalars. pdfTeX accepts some destinations that
/// are not well-formed UTF-16, and an explicit suppression blocks fallback.
extension PDFGlyphUnicodeMapping: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .suppressed
        } else {
            self = .destination(hexadecimal: try container.decode(String.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .destination(let hexadecimal): try container.encode(hexadecimal)
        case .suppressed: try container.encodeNil()
        }
    }
}

extension PageDocument {
    /// Resolve only explicit registrations for an already identified glyph.
    /// `texFont` is the unprefixed TFM name, such as `cmr10`. A font-specific
    /// suppression is returned as `.suppressed`; it does not fall back to the
    /// global glyph entry. Missing entries return nil without deriving Unicode
    /// from glyph names or consulting a format's implicit mapping table.
    /// This lookup does not change the page's text, glyphs, or output encoding.
    public func explicitPDFGlyphUnicodeMapping(for glyphName: String, texFont: String? = nil) -> PDFGlyphUnicodeMapping? {
        if let texFont, let specific = pdfGlyphToUnicodeMappings?["tfm:" + texFont + "/" + glyphName] {
            return specific
        }
        return pdfGlyphToUnicodeMappings?[glyphName]
    }
}
