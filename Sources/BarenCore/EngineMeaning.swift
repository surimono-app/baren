extension EngineJob {
    // Macro storage encodes a literal parameter token as a pair. TeX keeps
    // only the second token of that pair; the first marker's spelling is not
    // part of the saved meaning. Keep expansion storage unchanged, and use
    // this representation for the observable meaning and ifx comparison.
    func macroBodyForMeaning(_ body: TeXMacroBody, parameterMarker: TeXSymbol = .character("#", 6)) -> TeXMacroBody {
        // Appended bodies are already normalized, with literal marker pairs only.
        guard var result = body.plain else { return body }
        var index = 0
        while index < body.count {
            if body[index].symbol.category == 6, index + 1 < body.count {
                if body[index + 1].symbol.category == 6,
                   body[index].symbol != body[index + 1].symbol {
                    result[index] = body[index + 1]
                } else if body[index + 1].symbol.category != 6,
                          body[index].symbol != parameterMarker {
                    // A replacement's numbered argument has no saved marker
                    // character. Display uses the last declaration marker;
                    // ifx uses the canonical representation for comparison.
                    result[index].symbol = parameterMarker
                }
                index += 2
            } else {
                index += 1
            }
        }
        return TeXMacroBody(result)
    }

    private var meaningEscape: String {
        (0...255).contains(state.escapeCharacter) ? String(Unicode.Scalar(state.escapeCharacter)!) : ""
    }

    private func printedToken(_ symbol: TeXSymbol) -> String {
        switch fontIdentifiers.printed(symbol) {
        case .active(let scalar), .character(let scalar, _): return String(scalar)
        case .xeControl(let key):
            return key.escaped(by: state.escapeCharacter) + (key.needsSeparator(in: state.categories) ? " " : "")
        case .control(let name), .fontIdentifier(let name, _):
            if name.isEmpty { return meaningEscape + "csname" + meaningEscape + "endcsname " }
            if case .fontIdentifier = symbol { return meaningEscape + name + " " }
            let isWord = name.unicodeScalars.count > 1 || name.unicodeScalars.first.map { state.categories.isControlLetter($0) } == true
            return meaningEscape + name + (isWord ? " " : "")
        case .loaderBoundary: return ""
        }
    }

    func meaning(of token: TeXToken) throws -> String {
        func primitive(_ symbol: TeXSymbol) throws -> String {
            switch symbol.formatCharacterMeaning {
            case .character(let scalar, let category):
                if (16...19).contains(category) { return "kanji character " + String(scalar) }
                let descriptions = [1:"begin-group character ", 2:"end-group character ", 3:"math shift character ",
                    4:"alignment tab character ", 6:"macro parameter character ", 7:"superscript character ",
                    8:"subscript character ", 10:"blank space ", 11:"the letter ", 12:"the character "]
                guard let label = descriptions[category] else { throw fail("Unsupported token category in meaning") }
                return label + String(scalar)
            case .fontIdentifier(_, .some(let font)): return try "select font " + physicalFontDescription(font)
            case .fontIdentifier(_, nil): return "select font nullfont"
            case .control("nullfont"): return "select font nullfont"
            case .control(let name):
                // LaTeX saves the primitive before replacing the public
                // environment command. An alias keeps the primitive's name.
                if name == "@@end" { return meaningEscape + "end" }
                if ["topmark", "firstmark", "botmark", "splitfirstmark", "splitbotmark"].contains(name) {
                    let tokens = try readMarkValue(name, deferBranchAt: nil)
                    return meaningEscape + name + ":" + tokens.map {
                        let text = printedToken($0.symbol)
                        return $0.symbol.category == 6 ? text + text : text
                    }.joined()
                }
                return meaningEscape + name
            case .active, .xeControl: return "undefined"
            case .loaderBoundary: throw fail("Incomplete meaning operand")
            }
        }
        if actsAsRelaxAfterNoexpand(token) { return meaningEscape + "relax" }
        switch getMeaning(token) {
        case .noexpandRelax: return meaningEscape + "relax"
        case .textFont(let font): return try "select font " + physicalFontDescription(font)
        case .japaneseFont(let font): return "select font " + japaneseFontDescription(font)
        case .undefined: return "undefined"
        case .alias(let original): return try primitive(original)
        case .characterConstant(let n): return meaningEscape + "char\"" + String(n, radix:16, uppercase:true)
        case .japaneseCharacterConstant(let n): return meaningEscape + "kchar\"" + String(n, radix:16, uppercase:true)
        case .mathCharacterConstant(let n): return meaningEscape + "mathchar\"" + String(n, radix:16, uppercase:true)
        case .countRegister(let n): return meaningEscape + "count" + String(n)
        case .dimensionRegister(let n): return meaningEscape + "dimen" + String(n)
        case .muSkipRegister(let n): return meaningEscape + "muskip" + String(n)
        case .skipRegister(let n): return meaningEscape + "skip" + String(n)
        case .tokenRegister(let n): return meaningEscape + "toks" + String(n)
        case .macro(let macro):
            var prefix = ""
            for (flag,name) in [(macro.isProtected,"protected"),(macro.isLong,"long"),(macro.isOuter,"outer")] where flag {
                prefix += meaningEscape + name
            }
            var text = (prefix.isEmpty ? "" : prefix + " ") + "macro:"
            text += macro.prefix.map { printedToken($0.symbol) }.joined()
            for (i, delimiter) in macro.delimiters.enumerated() {
                let marker = macro.parameterMarkers.isEmpty ? TeXSymbol.character("#", 6) : macro.parameterMarkers[i]
                text += printedToken(marker) + String(i+1) + delimiter.map { printedToken($0.symbol) }.joined()
            }
            return text + "->" + macroBodyForMeaning(macro.body, parameterMarker: macro.parameterMarkers.last ?? .character("#", 6))
                .map { printedToken($0.symbol) }.joined()
        case nil: return try isDefined(token.symbol) ? primitive(token.symbol) : "undefined"
        }
    }
}
