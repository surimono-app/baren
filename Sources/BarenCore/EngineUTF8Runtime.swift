extension EngineJob {
    /// The core accepts Unicode scalar text, while an external LaTeX class
    /// selects the format's active-octet input convention. A caller's explicit
    /// catcodes or UseRawInputEncoding survive this format boundary.
    func installLaTeXUTF8Input() throws {
        guard !engineProfile.isJapanese,
              !availableForDefinition(.control("inputencodingname")),
              try textValue([controlToken("inputencodingname")]) == "utf8" else { return }
        state.categories.enableLaTeXUTF8Input()
    }

    /// In pdfTeX profiles, one-byte tokens carry octets even before an external
    /// class enables active UTF-8 input: filecontents can set their catcodes
    /// itself. Decode these octets once at the text-output boundary, not as
    /// independent U+00xx scalars. Japanese character tokens keep their own
    /// output convention. Retokenization retains the original token spellings.
    func spellDiagnosticTokens(_ tokens: [TeXToken]) throws -> String {
        guard engineProfile.usesPDFTeXPrimitives else { return try spellTokens(tokens) }
        var bytes: [UInt8] = [], original = ""
        try spellTokens(tokens) { part, spelling in
            original += part
            if spelling == .single, part.unicodeScalars.allSatisfy({ $0.value <= 255 }) {
                bytes.append(contentsOf: part.unicodeScalars.map { UInt8($0.value) })
            } else {
                bytes.append(contentsOf: part.utf8)
            }
        }
        return String(validating: bytes, as: UTF8.self) ?? original
    }
}
