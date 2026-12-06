extension EngineJob {
    // str_*:n first stringifies its argument, without expanding its macros.
    // The fixed pdfTeX-format kernel interprets those strings as UTF-8 bytes.
    // Use its pinned Unicode tables, not the host Swift/ICU case algorithms.
    func expandStringCase(_ mode: UnicodeStringCase, at source: SourcePoint) throws {
        var bytes: [UInt8] = []
        var invalidSpelling = false
        try spellTokens(argument()) { part, spelling in
            for scalar in part.unicodeScalars {
                if scalar.value < 128 || spelling != .single || !engineProfile.usesPDFTeXPrimitives {
                    bytes.append(contentsOf: scalar.utf8)
                } else if scalar.value <= 255 {
                    bytes.append(UInt8(scalar.value))
                } else {
                    invalidSpelling = true
                }
            }
        }
        guard !invalidSpelling else { throw fail("String case conversion requires UTF-8 input spelling") }
        guard let input = String(validating: bytes, as: UTF8.self) else {
            throw fail("Invalid UTF-8 in expl3 string case conversion")
        }
        if !engineProfile.usesPDFTeXPrimitives && input.unicodeScalars.contains(where: { $0.value >= 128 }) {
            throw fail("Non-ASCII expl3 string case conversion requires the standard or dvi profile")
        }
        guard !input.unicodeScalars.contains(where: { $0.value > 0xFFFF }) else {
            throw fail("Non-BMP expl3 string case conversion is unsupported by the fixed reference kernel")
        }
        var result = String.UnicodeScalarView()
        for scalar in input.unicodeScalars {
            for codepoint in UnicodeCaseTables.map(scalar.value, mode: mode) {
                result.append(Unicode.Scalar(codepoint)!)
            }
        }
        try push(symbolList(String(result), source, rawUTF8: true))
    }
}
