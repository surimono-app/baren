extension EngineJob {
    /// The core accepts Unicode scalar text, while an external LaTeX class
    /// selects the format's active-octet input convention. A caller's explicit
    /// catcodes or UseRawInputEncoding survive this format boundary.
    func installLaTeXUTF8Input() throws {
        guard !usesXeTokens, !engineProfile.isJapanese,
              !availableForDefinition(.control("inputencodingname")),
              try textValue([controlToken("inputencodingname")]) == "utf8" else { return }
        state.categories.enableLaTeXUTF8Input()
    }

    /// The error can be read ahead (for example after a skip) or saved in
    /// a macro. Match its source and unexpanded message against the format,
    /// not the current input frame or the text of the expanded diagnostic.
    func isUndefinedUnicodeReport(_ command: TeXToken, message: [TeXToken]) throws -> Bool {
        let handler = "UTFviii@undefined@err"
        guard command.symbol == .control("@latex@error"),
              case .macro(let original)? = try Self.kernelControlMeaning(handler) else { return false }
        let body = original.body
        if command.point != body.first?.point {
            // inputenc may load the same handler again from utf8.def.
            let token = controlToken(handler)
            guard case .macro(let current)? = getMeaning(token),
                  command.point == current.body.first?.point,
                  try hasKernelMeaning(token, named: handler) else { return false }
        }
        // Match the fixed text on both sides of #1. In utf8.def a
        // multibyte character passes a u8: name, but an active control
        // character passes a colon followed by its string representation.
        guard body.count > 2, body[0].symbol == command.symbol, body[1].symbol.category == 1 else { return false }
        let template = body.dropFirst(2).prefix { $0.symbol.category != 2 }
        guard let slot = template.firstIndex(where: { $0.symbol.category == 6 }),
              slot + 1 < template.endIndex, template[slot + 1].symbol == .character("1", 12) else { return false }
        let prefix = template[..<slot], suffix = template[(slot + 2)...]
        guard message.count > prefix.count + suffix.count,
              message.prefix(prefix.count).elementsEqual(prefix, by: { $0.symbol == $1.symbol }),
              message.suffix(suffix.count).elementsEqual(suffix, by: { $0.symbol == $1.symbol }) else { return false }
        let argument = message.dropFirst(prefix.count).dropLast(suffix.count)
        if argument.count == 1, case .control(let name) = argument.first?.symbol { return name.hasPrefix("u8:") }
        if argument.count == 2, case .character(":", _) = argument.first?.symbol,
           case .character = argument.last?.symbol { return true }
        return false
    }

    /// In pdfTeX profiles, one-byte tokens carry octets even before an external
    /// class enables active UTF-8 input: filecontents can set their catcodes
    /// itself. Decode these octets once at the text-output boundary, not as
    /// independent U+00xx scalars. Japanese character tokens keep their own
    /// output convention. Retokenization retains the original token spellings.
    func spellDiagnosticTokens(_ tokens: [TeXToken]) throws -> String {
        // Both the XeTeX reader and the experimental Lua bridge already
        // supply scalars. Adjacent U+00xx tokens can look like UTF-8 bytes.
        guard !usesXeTokens, !state.categories.readsLuaScalars, engineProfile.usesPDFTeXPrimitives else {
            return try spellTokens(tokens)
        }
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
