// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// Public LaTeX document-command declarations used by classes, including jlreq.
// The argument grammar is compiled once at declaration time. Source spans remain
// attached to default values so diagnostics in those values point back to the file.
struct DocumentArgument: Equatable {
    enum Kind { case mandatory, star, optional, optionalGroup, requiredDelimited }
    let kind: Kind
    let allowsParagraph: Bool
    let fallback: [TeXToken]
    var opening: TeXSymbol = .character("[", 12)
    var closing: TeXSymbol = .character("]", 12)

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.allowsParagraph == rhs.allowsParagraph
            && lhs.fallback.map(\.symbol) == rhs.fallback.map(\.symbol)
            && lhs.opening == rhs.opening && lhs.closing == rhs.closing
    }
}

extension EngineJob {
    // The first hyphen in the kernel sentinel has category 11. A user typing
    // the same visible text therefore supplies an ordinary optional value.
    static let noValueSymbols = "-NoValue".unicodeScalars.map { TeXSymbol.character($0, 11) } + [.character("-", 12)]

    func noValueTokens() -> [TeXToken] {
        Self.noValueSymbols.map { TeXToken(symbol: $0, point: point) }
    }

    func declareDocumentCommand() throws {
        let declaration = try textArg()
        let expandable = declaration.hasSuffix("-expandable")
        let mode = expandable ? String(declaration.dropLast("-expandable".count)) : declaration
        let name = try argument().filter { $0.symbol.category != 10 }
        guard name.count == 1 else { throw fail("Expected one document command name") }
        let target = try definitionTarget(name[0])
        let spec = try argument(), body = try argument()
        let exists = isDefined(target) && primitiveName(name[0]) != "relax"
        if mode == "provide" && exists { return }
        if mode == "new" && exists { throw fail("Document command already defined: " + target.notation) }
        if mode == "renew" && !exists { throw fail("Undefined document command: " + target.notation) }

        let parameters = try parseDocumentArguments(spec, expandable: expandable)
        try validateBody(body, parameters: parameters.count)
        // With the format escape character, cs_to_str:N drops the
        // single unescaped character of an active command.
        let code = controlToken((target.name ?? "") + " code")
        // Kernel wrappers with only equally long mandatory arguments pass
        // the input stream straight to the code macro. Other wrappers save
        // their scanner with the public command, including after a \\let.
        let uniformMandatory = parameters.allSatisfy {
            $0.kind == .mandatory && $0.allowsParagraph == parameters.first?.allowsParagraph
        }
        let implementation = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: parameters.count),
                                      body: body, optionalFirst: nil,
                                      isLong: !uniformMandatory || parameters.first?.allowsParagraph == true,
                                      isProtected: !expandable)
        assign(code.symbol, .macro(implementation), global: false)
        var forwarded = [code]
        if !uniformMandatory {
            for index in parameters.indices {
                let mark = TeXToken(symbol: .character("#", 6), point: point)
                forwarded += braceKeyArgument([mark] + symbolList(String(index + 1), point))
            }
        }
        var wrapper = TeXMacro(prefix: [], delimiters: [], body: forwarded, optionalFirst: nil, isProtected: !expandable,
                               documentArguments: uniformMandatory ? nil : parameters)
        wrapper.isDocumentCommandWrapper = true
        assign(target, .macro(wrapper), global: false)
    }

    private func parseDocumentArguments(_ spec: [TeXToken], expandable: Bool) throws -> [DocumentArgument] {
        try scanArgument(spec) {
            var result: [DocumentArgument] = []
            var longNext = false
            while let token = try raw() {
                if token.symbol.category == 10 { continue }
                if token.symbol.literal == "+" {
                    guard !longNext else { throw fail("Repeated + in document command argument specification") }
                    longNext = true
                    continue
                }
                let kind: DocumentArgument.Kind
                var fallback: [TeXToken] = []
                var opening = TeXSymbol.character("[", 12), closing = TeXSymbol.character("]", 12)
                switch token.symbol.literal {
                case "m": kind = .mandatory
                case "s": kind = .star; opening = .character("*", 12)
                case "t":
                    kind = .star
                    opening = try documentSpecificationDelimiter()
                case "o":
                    kind = .optional
                    fallback = noValueTokens()
                case "O":
                    kind = .optional
                    fallback = try argument()
                case "g", "G":
                    // The kernel alone does not provide these legacy argument types.
                    // Require the public package even if the compatibility module
                    // defines normalizers. Loading that module alone does not
                    // install these argument types in the pinned LaTeX kernel.
                    let type = token.symbol.literal == "G" ? "G" : "g"
                    let registered = ["__cmd", "__xparse"].contains { module in
                        let name = module + "_normalize_type_" + type + ":w"
                        if case .macro? = getMeaning(controlToken(name)) { return true }
                        return false
                    }
                    guard registered, loader.loaded["xparse.sty"] != nil else {
                        throw fail("Unsupported document command argument specification: " + token.symbol.notation)
                    }
                    guard !expandable else {
                        throw fail("Optional groups are not allowed in an expandable document command")
                    }
                    kind = .optionalGroup
                    fallback = type == "G" ? try argument() : noValueTokens()
                case "d", "D", "r", "R":
                    kind = ["r", "R"].contains(token.symbol.literal) ? .requiredDelimited : .optional
                    opening = try documentSpecificationDelimiter()
                    closing = try documentSpecificationDelimiter(allowEndGroup: true)
                    fallback = ["D", "R"].contains(token.symbol.literal) ? try argument() : noValueTokens()
                default: throw fail("Unsupported document command argument specification: " + token.symbol.notation)
                }
                guard result.count < 9 else { throw fail("A document command accepts at most nine arguments") }
                // A Boolean test does not collect an argument, so + has no
                // effect on its longness in the upstream kernel.
                let allowsParagraph = kind == .star ? false : longNext
                if expandable && kind != .star && !allowsParagraph && result.contains(where: { $0.allowsParagraph }) {
                    throw fail("A short argument cannot follow a long argument in an expandable document command")
                }
                result.append(DocumentArgument(kind: kind, allowsParagraph: allowsParagraph, fallback: fallback,
                                               opening: opening, closing: closing))
                longNext = false
            }
            guard !longNext else { throw fail("Missing argument after + in document command specification") }
            if expandable, let last = result.last, last.kind != .mandatory && last.kind != .requiredDelimited {
                throw fail("An expandable document command must end with a mandatory argument")
            }
            for parameter in result { try validateBody(parameter.fallback, parameters: result.count) }
            return result
        }
    }

    private func documentSpecificationDelimiter(allowEndGroup: Bool = false) throws -> TeXSymbol {
        let tokens = try argument().filter { $0.symbol.category != 10 }
        guard tokens.count == 1 else { throw fail("A document command delimiter must be one token") }
        let token = tokens[0]
        if !allowEndGroup && (sameMeaning(token, controlToken("bgroup")) || sameMeaning(token, controlToken("egroup"))) {
            throw fail("A document command opening delimiter cannot be a group token")
        }
        return token.symbol
    }

    func readDocumentArguments(_ spec: [DocumentArgument], expandable: Bool = false) throws -> [[TeXToken]] {
        var values: [[TeXToken]] = []
        var missing: [Int] = []
        for (index, parameter) in spec.enumerated() {
            let value: [TeXToken]
            switch parameter.kind {
            case .mandatory:
                value = try argument(allowParagraph: parameter.allowsParagraph)
            case .star:
                let matched = try documentDelimiter(parameter.opening, expandable: expandable,
                                                    peekByMeaning: !expandable)
                value = [controlToken(matched ? "BooleanTrue" : "BooleanFalse")]
            case .optionalGroup:
                if try hasDocumentGroup() {
                    value = try argument(allowParagraph: parameter.allowsParagraph)
                } else {
                    value = []; missing.append(index)
                }
            case .optional, .requiredDelimited:
                if try documentDelimiter(parameter.opening, expandable: expandable) {
                    value = try documentDelimitedValue(opening: parameter.opening, closing: parameter.closing)
                } else {
                    guard parameter.kind != .requiredDelimited else {
                        throw fail("Required document command argument missing: expected " + parameter.opening.notation)
                    }
                    value = []; missing.append(index)
                }
            }
            if !parameter.allowsParagraph && value.contains(where: { $0.symbol == .control("par") }) {
                throw fail("Paragraph ended before a short document command argument was complete")
            }
            values.append(value)
        }
        // Resolve original omissions simultaneously. The fixed kernel tries
        // at most nine substitutions. A pure cycle can already be stable at
        // the no-value sentinel, while a growing cycle must be diagnosed.
        for index in missing { values[index] = noValueTokens() }
        for _ in 0..<9 {
            let previous = values
            for index in missing {
                values[index] = try replacingParameters(in: spec[index].fallback, arguments: previous)
            }
            let equal: Bool
            if expandable {
                equal = try zip(values, previous).allSatisfy {
                    try spellTokens($0.0).utf8.elementsEqual(spellTokens($0.1).utf8)
                }
            } else {
                equal = values.map({ $0.map(\.symbol) }) == previous.map({ $0.map(\.symbol) })
            }
            if equal { return values }
        }
        throw fail("Circular document command argument defaults")
    }

    // The xparse grabber peeks by meaning but passes the original token to
    // an undelimited macro. A \let alias of { is therefore a one-token value.
    // Spaces are consumed only on a match, and no macro is expanded here.
    private func hasDocumentGroup() throws -> Bool {
        var spaces: [TeXToken] = []
        let space = controlToken("c_space_token")
        while let token = try raw(stopAtLoaderEnd: true, documentPeek: true) {
            if sameMeaning(token, space) {
                spaces.append(TeXToken(symbol: .character(" ", 10), point: token.point))
                continue
            }
            let match = sameMeaning(token, controlToken("c_group_begin_token"))
            try push(match ? [token] : spaces + [token])
            return match
        }
        try push(spaces)
        return false
    }

    private func documentDelimiter(_ expected: TeXSymbol, expandable: Bool,
                                   peekByMeaning: Bool = false) throws -> Bool {
        var spaces: [TeXToken] = []
        while let t = try raw(stopAtLoaderEnd: true, documentPeek: !expandable) {
            if t.symbol.category == 10 { spaces.append(t); continue }
            if peekByMeaning, t.symbol.category == nil, !t.frozenRelax, !t.alignmentEnd,
               case .alias(let character)? = state.definitions.lookup(t, skipped: false),
               case .character = character {
                // Protected Boolean grabbers skip implicit spaces and compare
                // character meanings. Named delimiters use identity.
                if character == .character(" ", 10) {
                    spaces.append(TeXToken(symbol: character, point: t.point))
                    continue
                }
                if character == expected { return true }
            }
            let match: Bool
            if peekByMeaning, case .active = expected {
                // The kernel spells an active token as a single character.
                // Unlike a named command, its meaning can match an alias.
                // Never treat a private boundary as an undefined command.
                match = t.symbol != .loaderBoundary &&
                    sameMeaning(t.storedToken, TeXToken(symbol: expected, point: t.point))
            } else {
                match = t.symbol == expected
            }
            if match {
                // Consuming a delimiter is an argument scan, even after a peek.
                if !expandable { _ = try checkOuter(t) }
                return true
            }
            // The expandable upstream scanner sees an undelimited argument.
            // A single-token group therefore tests like the enclosed token.
            if expandable && t.symbol.category == 1 {
                let contents = try groupBody(storing: true)
                if contents.count == 1 && contents[0].symbol == expected { return true }
                try push(spaces + braceKeyArgument(contents))
                return false
            }
            try push(spaces + [t])
            return false
        }
        try push(spaces)
        return false
    }

    private func documentDelimitedValue(opening: TeXSymbol, closing: TeXSymbol) throws -> [TeXToken] {
        var contents: [TeXToken] = [], braces = 0, brackets = 1
        var firstGroupEnd: Int?
        while true {
            let token = try take("document command optional argument")
            if braces == 0 && token.symbol == closing {
                brackets -= 1
                if brackets == 0 {
                    if contents.first?.symbol.category == 1 && firstGroupEnd == contents.count - 1 {
                        return Array(contents.dropFirst().dropLast())
                    }
                    return contents
                }
            } else if braces == 0 && token.symbol == opening {
                brackets += 1
            }
            switch token.symbol {
            case .character(_, 1): braces += 1
            case .character(_, 2):
                braces -= 1
                guard braces >= 0 else { throw fail("Unbalanced document command optional argument") }
                if braces == 0 && firstGroupEnd == nil { firstGroupEnd = contents.count }
            default: break
            }
            guard contents.count < 250_000 else { throw fail("Oversized document command optional argument") }
            contents.append(token)
        }
    }
}
