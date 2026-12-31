// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

extension EngineJob {
    func installRobust(_ target: TeXSymbol, meaning: TeXMeaning, global: Bool) {
        guard let name = target.name else { return }
        let hidden = generatedControl(name + " ")
        var wrapper: [TeXSymbol] = []
        if name.unicodeScalars.count == 1, let scalar = name.unicodeScalars.first,
           (state.categories[scalar]) != 11 {
            wrapper = [.control("x@protect"), target]
        }
        wrapper += [.control("protect"),hidden]
        assign(hidden, meaning, global: global)
        let macro = TeXMacro(prefix: [], delimiters: [], body: wrapper.map { TeXToken(symbol: $0, point: point) }, optionalFirst: nil)
        assign(target, .macro(macro), global: global)
    }

    func makeRobust() throws {
        let name = try register(argument())
        let target = generatedControl(name)
        guard isDefined(target), !availableForDefinition(target) else { throw fail("Cannot make undefined command robust: " + target.notation) }
        let hidden = generatedControl(name + " ")
        if isDefined(hidden), !availableForDefinition(hidden) { return }
        var meaning = state.definitions[target] ?? .alias(target)
        // An optional command owns a second macro named by \string.
        // Move it to the hidden robust command as in the kernel's
        // \@kernel@rename@newcommand. A \let alias is not its owner.
        if case .macro(let macro) = meaning, macro.prefix.isEmpty, macro.delimiters.isEmpty,
           !macro.isLong, !macro.isOuter, macro.body.count >= 3,
           macro.body[0].symbol == .control("@protected@testopt"),
           macro.body[1].symbol == target, macro.body[2].symbol == generatedControl("\\" + name) {
            let original = macro.body[2]
            let inner = controlToken("\\" + name + " ")
            var tokens = try macro.body.tokens(in: self)
            tokens[1] = controlToken(name + " ")
            tokens[2] = inner
            assign(inner.symbol, meaningForLet(original), global: true)
            assign(original.symbol, .undefined, global: true)
            meaning = .macro(TeXMacro(prefix: [], delimiters: [], body: tokens, optionalFirst: nil))
        }
        installRobust(target, meaning: meaning, global: true)
    }

    func diagnosticText(typeout: Bool, expandWhileScanning: Bool = false) throws -> String {
        if expandWhileScanning {
            var opening = try expandedOperand("opening brace of message")
            while primitiveName(opening) == "relax" { opening = try expandedOperand("opening brace of message") }
            try expect(opening, 1, "opening brace of message")
            restrictedScanDepth += 1
            defer { restrictedScanDepth -= 1 }
            return try spellDiagnosticTokens(expandedListBody(use: .diagnostic, balanced: true))
        }
        return try diagnosticText(tokens: argument(), typeout: typeout)
    }

    // The native path retains structured errors and missing-input details.
    // Bind \MessageBreak during expansion as GenericError does, so a macro
    // can produce a break and an alias saved before the call stays distinct.
    func latexDiagnostic(_ message: [TeXToken], command: String,
                         source: [TeXToken]) throws -> (origin: String, detail: String) {
        let key = TeXSymbol.control("MessageBreak")
        let saved = state.definitions[key]
        var body = symbolList("\n", point)
        if command.hasPrefix("@latex@") {
            body += Array(repeating: controlToken("space"), count: 3)
        } else {
            body += symbolList("(", point) + source + symbolList(")", point)
            if command.hasPrefix("Class") {
                body += symbolList(" ", point) + [controlToken("space")]
            }
        }
        body += Array(repeating: controlToken("@spaces"), count: command.hasPrefix("Package") ? 4 : 3)
        state.definitions[key] = .macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil))
        defer { state.definitions[key] = saved }
        // The sender is part of the printed message. It is not used to
        // open a file. An alias of \relax must keep its own spelling here.
        let origin: String
        if command.hasPrefix("@latex@") {
            origin = "LaTeX"
        } else {
            let sender = try diagnosticText(tokens: source, typeout: true)
            origin = (command.hasPrefix("Class") ? "Class " : "Package ") + sender
        }
        return (origin, try diagnosticText(tokens: message, typeout: true))
    }

    func diagnosticText(tokens: [TeXToken], typeout: Bool) throws -> String {
        let previousWriteMode = inWriteExpansion
        if typeout { inWriteExpansion = true }
        defer { inWriteExpansion = previousWriteMode }
        let protect = TeXSymbol.control("protect")
        let old = state.definitions[protect]
        if typeout { state.definitions[protect] = .alias(.control("string")) }
        defer { if typeout { state.definitions[protect] = old } }
        return try spellDiagnosticTokens(expandList(tokens, use: .diagnostic))
    }

    func spellTokens(_ tokens: [TeXToken]) throws -> String {
        var text = ""
        try spellTokens(tokens) { part, _ in text += part }
        return text
    }

    // A control sequence's escape is one TeX byte. Its name can contain
    // UTF-8 source characters. Keep those origins when serializing a list
    // that will be read again (detokenize or the scantokens pseudo-file).
    func spellTokens(_ tokens: [TeXToken], emit: (String, TeXToken.Spelling) -> Void) throws {
        let escape = controlEscape
        for token in tokens {
            switch fontIdentifiers.printed(token.symbol) {
            case .xeControl(let key):
                emit(key.escaped(by: state.escapeCharacter), .single)
                if key.needsSeparator(in: state.categories) { emit(" ", .single) }
            case .control(let name), .fontIdentifier(let name, _):
                if name.isEmpty { emit(escape + "csname" + escape + "endcsname ", .single); continue }
                emit(escape, .single)
                emit(name, token.spelling)
                if case .fontIdentifier = token.symbol { emit(" ", .single) }
                else if name.unicodeScalars.count > 1 || name.unicodeScalars.first.map({ state.categories.isControlLetter($0) }) == true {
                    emit(" ", .single)
                }
            case .active(let c), .character(let c, _):
                emit(String(c), token.spelling)
                if token.symbol.category == 6 { emit(String(c), token.spelling) }
            case .loaderBoundary: throw fail("Unexpected document loader boundary in diagnostic")
            }
        }
    }

    // TeX's back_input stores the token identity, not the one-read noexpand
    // marker consumed by get_x_token. Use this only for actual scanner
    // backtracking; expression-precedence lookahead is not another TeX read.
    func putBackExpanded(_ token: TeXToken) throws {
        try push([token.storedToken])
    }

    func putBackExpanded(_ tokens: [TeXToken]) throws {
        try push(tokens.map(\.storedToken))
    }

    func meaningForLet(_ token: TeXToken) -> TeXMeaning {
        if actsAsRelaxAfterNoexpand(token) { return .noexpandRelax }
        return getMeaning(token) ?? (isDefined(token.symbol) ? .alias(token.symbol) : .undefined)
    }

    private static let suppressedExpandableNames: Set<String> = [
        "tabular","endtabular","detokenize","pdfcreationdate","pdffilemoddate","pdffilesize","unexpanded","scantokens","eTeXrevision","baren@propitem","baren@propin","baren@expNV","baren@boolexpr","baren@dimcompare","expanded","baren@documentbool","baren@ifdocumentcommand","baren@novalue","baren@novaluepredicate","baren@zerointstep","baren@streq","baren@streqv","baren@expnnv","baren@trimspaces","baren@strcase","baren@strcasef","baren@strcasetf","baren@strcasevf","baren@strlowercase","baren@struppercase","baren@strcasefold","baren@textcaseaux",
        "ifydir","iftdir","ifmdir","baren@badvariable","baren@keyvalerror","baren@keyexists","baren@clistsanitize","baren@clistwrap",
        "string","meaning","romannumeral","if","ifcat","ifcsname","noexpand","expandafter","csname","ifhmode","ifvmode","ifmmode","iftrue","iffalse","ifdefined","ifnum","ifx",
        "fontname","jobname","ifeof","ifdim","ifcase","ifodd","or","else","fi","number","the","arabic","roman","Roman",
        "@arabic","@roman","@Roman","value",
        "IfBlankTF","MakeUppercase","MakeLowercase","baren@unexposedfloatlist",
        "leftmarginkern","rightmarginkern",
        "topmark","firstmark","botmark","splitfirstmark","splitbotmark",
        "topmarks","firstmarks","botmarks","splitfirstmarks","splitbotmarks",
        // TeX classifies input/endinput as expandable even though this engine
        // dispatches their file-frame operations from execute.
        "input","endinput"
    ]

    // A noexpanded macro/expandable primitive has relax's current command,
    // while its original token survives if a scanner puts it back. Named
    // registers and other nonexpandable commands retain their own meaning.
    func actsAsRelaxAfterNoexpand(_ token: TeXToken) -> Bool {
        guard token.protected else { return false }
        let symbol: TeXSymbol
        switch getMeaning(token) {
        case .macro?, .undefined?: return true
        case .alias(let original)?: symbol = original
        case nil: symbol = token.symbol
        default: return false
        }
        guard symbol.literal == nil else { return false }
        guard let name = symbol.primitiveSpelling else { return true }
        if name == "DeclareFixedFont" { return !(engineProfile.isJapanese && pageProfileActive) }
        if usesXeTokens, name == "Uchar" || name == "Ucharcat" || name == "XeTeXrevision" || name == "strcmp" { return true }
        if ["jis", "kuten", "euc", "sjis", "ucs", "toucs", "tojis", "kansuji"].contains(name), engineProfile.isJapanese { return true }
        if engineProfile.usesPDFTeXPrimitives,
           ["pdftexrevision", "pdftexbanner", "pdfstrcmp", "pdfmatch", "pdflastmatch"].contains(name) ||
            PDFTeXEscape.names.contains(name) { return true }
        if ["ptexrevision", "uptexrevision"].contains(name), engineProfile.isJapanese { return true }
        return Self.suppressedExpandableNames.contains(name) || name == "unless" || conditionalCode(name) != nil
            || !(isBuiltin(name) || engineProfile.hasJapanesePrimitive(name) || ["hyphenchar", "skewchar"].contains(name) || Self.glueParameterNames.contains(name)
                 || isIntegerParameter(name) || state.dimensions[name] != nil)
    }
}
