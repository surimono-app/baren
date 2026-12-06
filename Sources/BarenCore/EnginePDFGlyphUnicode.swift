/// The last explicit registration for a PDF glyph name.
public enum PDFGlyphUnicodeMapping: Equatable, Sendable {
    /// A hexadecimal ToUnicode destination. Single numeric values use UTF-16BE;
    /// space-separated input keeps pdfTeX's concatenated hexadecimal spelling,
    /// which is not necessarily a well-formed Unicode string.
    case destination(hexadecimal: String)
    /// A numeric value outside 0...10FFFF disables this glyph's mapping,
    /// including a font-specific entry's fallback to a global glyph name.
    case suppressed
}

extension EngineJob {
    func registerPDFGlyphToUnicode() throws {
        guard !refs.replayingAuxiliary else {
            throw fail("Glyph-to-Unicode registration during auxiliary replay is unsupported")
        }
        let glyph = try pdfGlyphUnicodeGeneralText()
        let rawValue = try pdfGlyphUnicodeGeneralText()
        var bytes = Array(rawValue.utf8.drop(while: { $0 == 32 }))

        // The original removes leading spaces before checking the spelling.
        // An invalid spelling still reports any trailing spaces verbatim.
        guard !glyph.isEmpty, !bytes.isEmpty,
              bytes.allSatisfy({ $0 == 32 || (48...57).contains($0) || (65...70).contains($0) }) else {
            messages.append("ToUnicode warning: invalid parameter(s): `" + glyph + "' => `"
                            + String(decoding: bytes, as: UTF8.self) + "'")
            return
        }
        while bytes.last == 32 { bytes.removeLast() }

        // A sequence is copied as hexadecimal digits, without scalar parsing
        // or automatic four-digit padding of its individual components.
        if bytes.contains(32) {
            pdfGlyphToUnicodeMappings[glyph] = .destination(hexadecimal: String(decoding: bytes.filter { $0 != 32 }, as: UTF8.self))
            return
        }

        // Saturation matches the frozen 64-bit reference's warning value and
        // avoids overflow for arbitrarily long, syntactically valid input.
        var value: UInt64 = 0
        for byte in bytes {
            let digit = UInt64(byte < 65 ? byte - 48 : byte - 55)
            let product = value.multipliedReportingOverflow(by: 16)
            let sum = product.partialValue.addingReportingOverflow(digit)
            value = product.overflow || sum.overflow ? UInt64.max : sum.partialValue
        }
        guard value <= 0x10FFFF else {
            // Unlike a malformed spelling, an out-of-range numeric value
            // replaces an existing entry with an explicit suppression.
            pdfGlyphToUnicodeMappings[glyph] = .suppressed
            messages.append("ToUnicode warning: value out of range [0,10FFFF]: "
                            + String(value, radix: 16, uppercase: true))
            return
        }
        let hexadecimal: String
        if value <= 0xFFFF {
            hexadecimal = Self.pdfGlyphUnicodeHexWord(value)
        } else {
            let offset = value - 0x10000
            hexadecimal = Self.pdfGlyphUnicodeHexWord(0xD800 + (offset >> 10))
                + Self.pdfGlyphUnicodeHexWord(0xDC00 + (offset & 0x3FF))
        }
        pdfGlyphToUnicodeMappings[glyph] = .destination(hexadecimal: hexadecimal)
    }

    private static func pdfGlyphUnicodeHexWord(_ value: UInt64) -> String {
        let text = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 4 - text.count)) + text
    }

    private func pdfGlyphUnicodeGeneralText() throws -> String {
        var opening = try expandedOperand("opening brace of pdfglyphtounicode")
        while primitiveName(opening) == "relax" {
            opening = try expandedOperand("opening brace of pdfglyphtounicode")
        }
        let aliasedOpeningBrace: Bool
        if case .alias(let symbol)? = getMeaning(opening) {
            aliasedOpeningBrace = symbol.category == 1
        } else {
            aliasedOpeningBrace = false
        }
        guard opening.symbol.category == 1 || primitiveName(opening) == "bgroup" || aliasedOpeningBrace else {
            throw fail("Expected opening brace of pdfglyphtounicode")
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let text = try spellDiagnosticTokens(expandedListBody(use: .diagnostic, balanced: true))
        // pdfTeX passes both arguments to its mapping table as C strings.
        // Tokens following a NUL are scanned but do not belong to the key or value.
        return String(decoding: text.utf8.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
}
