// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
// Construct expansion wrappers from the base signature. Only arguments up to
// the last conversion are scanned; the base reads its remaining arguments.
extension EngineJob {
    func declareExplVariants() throws {
        let base = try nonspace("expl3 base function")
        guard let name = base.symbol.name, let colon = name.lastIndex(of: ":") else {
            throw fail("Expected an expl3 base function with a colon")
        }
        let signature = Array(name[name.index(after: colon)...])
        for tokens in try splitKeys(argument(), on: ",") where !tokens.isEmpty {
            let prefix = Array(try spellTokens(tokens))
            if prefix.contains("x") {
                guard afterAssignmentToken == nil else {
                    throw fail("Pending afterassignment is unsupported during expl3 x variant generation")
                }
                guard state.globalDefinitions == 0 else {
                    throw fail("Nonzero globaldefs is unsupported during expl3 x variant generation")
                }
            } else if prefix.contains("f") {
                guard afterAssignmentToken == nil else {
                    throw fail("Pending afterassignment is unsupported during expl3 f variant generation")
                }
                guard state.globalDefinitions == 0 else {
                    throw fail("Nonzero globaldefs is unsupported during expl3 f variant generation")
                }
            }
            guard prefix.count <= signature.count else {
                throw fail("Variant signature is longer than its base: " + String(prefix))
            }
            guard let last = prefix.indices.last(where: { prefix[$0] != signature[$0] }) else { continue }
            for index in 0...last where prefix[index] != signature[index] {
                let valid = (signature[index] == "N" && prefix[index] == "c") ||
                            (signature[index] == "n" && "exfoVv".contains(prefix[index]))
                guard valid else { throw fail("Unsupported expl3 variant: " + String(signature) + " to " + String(prefix)) }
            }
            let variant = String(prefix) + String(signature.dropFirst(prefix.count))
            let target = TeXSymbol.control(String(name[...colon]) + variant)
            if !availableForDefinition(target) { continue }
            // The format permits forward declarations. The wrapper must look
            // up the base at use time, including after a later redefinition.
            let adapter = controlToken("exp_args:N" + String(prefix[...last]))
            let adapterIsFree = prefix[...last].contains("f")
                ? availableForDefinition(adapter.symbol) : !isDefined(adapter.symbol)
            if adapterIsFree {
                try defineArgumentAdapter(adapter, bases: signature, prefix: prefix, last: last)
            }
            let protected: Bool
            if prefix[...last].contains("x") { protected = true }
            else if case .macro(let macro)? = getMeaning(base) { protected = macro.isProtected }
            else { protected = false }
            let body = [adapter, base]
            assign(target, .macro(TeXMacro(prefix: [], delimiters: [],
                                          body: body, optionalFirst: nil, isLong: true, isProtected: protected)), global: true)
        }
    }

    func declareExplConditional() throws {
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported during expl3 conditional declarations")
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let scope = try textArg()
        let protection = try textArg()
        let parameterMode = try textArg()
        guard ["new", "local", "global"].contains(scope),
              ["protected", "expandable"].contains(protection),
              ["count", "explicit"].contains(parameterMode) else {
            throw fail("Invalid expl3 conditional declaration mode")
        }
        let base = try nonspace("expl3 conditional function")
        guard let name = base.symbol.name, let colon = name.lastIndex(of: ":") else {
            throw fail("Expected an expl3 conditional name with a colon")
        }
        let signature = name[name.index(after: colon)...]
        var parameters: [[TeXToken]]
        var parameterMarkers: [TeXSymbol] = []
        var braceDelimiter: TeXToken?
        if parameterMode == "count" {
            guard signature.count <= 9 else { throw fail("Invalid conditional signature: " + name) }
            parameters = Array(repeating: [], count: signature.count + 1)
        } else {
            var template: [TeXToken] = []
            while true {
                let token = try take("conditional parameter text")
                if token.symbol.category == 1 {
                    if template.last?.symbol.category == 6 {
                        template.removeLast()
                        braceDelimiter = token
                    }
                    try push([token])
                    break
                }
                guard token.symbol.category != 2 else { throw fail("Unexpected closing brace in conditional parameter text") }
                template.append(token)
            }
            parameters = try macroParameterParts(template, markers: &parameterMarkers)
            if let braceDelimiter { parameters[parameters.count - 1].append(braceDelimiter) }
        }
        let forms = try splitKeys(argument(), on: ",")
        let body = try argument()
        try validateBody(body, parameters: parameters.count - 1)
        for tokens in forms where !tokens.isEmpty {
            let form = try spellTokens(tokens)
            let target: TeXToken
            let suffix: [TeXToken]
            switch form {
            case "TF":
                target = controlToken(name + form)
                suffix = []
            case "T":
                target = controlToken(name + form)
                suffix = [controlToken("use:n"), controlToken("use_none:n")]
            case "F":
                target = controlToken(name + form)
                suffix = braceKeyArgument([])
            case "p":
                guard protection != "protected" else { throw fail("A protected conditional cannot define a predicate") }
                target = controlToken(String(name[..<colon]) + "_p:" + signature)
                suffix = [controlToken("c_true_bool"), controlToken("c_false_bool")]
            default: throw fail("Unknown conditional form: " + form)
            }
            if scope == "new" { try requireFreeExplControl(target) }
            var replacement = body + [controlToken("exp_end:")] + suffix
            if let braceDelimiter { replacement.append(braceDelimiter) }
            let fn = TeXMacro(prefix: parameters[0], delimiters: Array(parameters.dropFirst()),
                              body: replacement, optionalFirst: nil, isLong: true,
                              isProtected: protection == "protected", parameterMarkers: parameterMarkers)
            assign(target.symbol, .macro(fn), global: scope != "local")
        }
    }

    /// The aliases retain their source's current meaning, including protection
    /// and parameter delimiters. Lower to ordinary let operations so scopes and
    /// globaldefs are handled by the same path as user-written assignments.
    func aliasExplConditionals() throws {
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let scope = try textArg()
        guard ["new", "local", "global"].contains(scope) else { throw fail("Invalid conditional alias scope") }
        let target = try nonspace("conditional alias target")
        let source = try nonspace("conditional alias source")
        let forms = try splitKeys(argument(), on: ",")
        var calls: [TeXToken] = []
        let command = scope == "new" ? "cs_new_eq:cc" : scope == "global" ? "cs_gset_eq:cc" : "cs_set_eq:cc"
        for tokens in forms where !tokens.isEmpty {
            let form = try spellTokens(tokens)
            let targetForm = try explConditionalForm(target, form: form)
            let sourceForm = try explConditionalForm(source, form: form)
            // The upstream cc path creates undefined names as local relax
            // before the let, even when globaldefs makes the alias global.
            calls += [controlToken(command)]
                + braceKeyArgument(symbolList(targetForm.symbol.name!, point))
                + braceKeyArgument(symbolList(sourceForm.symbol.name!, point))
        }
        try push(calls)
    }

    /// A generated variant resolves its base when called; unlike an equality
    /// alias, redefining the base changes subsequent calls through the variant.
    func variantExplConditionals() throws {
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported during conditional variant generation")
        }
        guard state.globalDefinitions == 0 else {
            throw fail("Nonzero globaldefs is unsupported during conditional variant generation")
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let base = try nonspace("conditional variant base")
        let variants = try argument()
        let forms = try splitKeys(argument(), on: ",")
        var calls: [TeXToken] = []
        for tokens in forms where !tokens.isEmpty {
            let target = try checkOuter(explConditionalForm(base, form: spellTokens(tokens)))
            guard isDefined(target.symbol), primitiveName(target) != "relax" else {
                throw fail("Undefined conditional base: " + target.symbol.notation)
            }
            calls += [controlToken("cs_generate_variant:Nn"), target] + braceKeyArgument(variants)
        }
        try push(calls)
    }

    private func explConditionalForm(_ base: TeXToken, form: String) throws -> TeXToken {
        guard let name = base.symbol.name, let colon = name.lastIndex(of: ":") else {
            throw fail("Expected an expl3 conditional name with a colon")
        }
        switch form {
        case "p": return controlToken(String(name[..<colon]) + "_p:" + name[name.index(after: colon)...])
        case "T", "F", "TF": return controlToken(name + form)
        default: throw fail("Unknown conditional form: " + form)
        }
    }

    private func defineArgumentAdapter(_ name: TeXToken, bases: [Character], prefix: [Character], last: Int) throws {
        // TeX macros take at most nine parameters including the target function.
        guard last < 8 else { throw fail("An argument adapter may convert at most eight arguments") }
        if prefix[...last].contains("f") {
            try defineFrontExpansionArgumentAdapter(name, bases: bases, prefix: prefix, last: last)
            return
        }
        let marker = TeXToken(symbol: .character("#", 6), point: point)
        func parameter(_ number: Int) -> [TeXToken] { [marker] + symbolList(String(number), point) }
        var call = [controlToken("noexpand")] + parameter(1)
        for index in 0...last {
            let arg = parameter(index + 2)
            let quoted = [controlToken("unexpanded")] + braceKeyArgument(arg)
            switch (bases[index], prefix[index]) {
            case ("N", "N"): call += quoted
            case ("n", "n"): call += braceKeyArgument(quoted)
            case ("n", "e"):
                // Finish e expansion before the outer adapter expansion. In an
                // x adapter this also preserves literal parameter characters
                // when the surrounding expanded definition validates its body.
                call += braceKeyArgument([controlToken("unexpanded"), controlToken("expanded")]
                                         + braceKeyArgument(braceKeyArgument(arg)))
            case ("n", "x"): call += braceKeyArgument(arg)
            case ("n", "o"):
                call += braceKeyArgument([controlToken("unexpanded"), controlToken("expandafter")] + braceKeyArgument(arg))
            case ("n", "V"):
                call += braceKeyArgument([controlToken("baren@expNV"), controlToken("unexpanded")] + arg)
            case ("n", "v"):
                // The name follows ordinary csname expansion, including local
                // relax creation for an undefined name. Retrieve its value once
                // through the same register-aware path as V; keep the value's
                // contents unexpanded before passing them to the base function.
                call += braceKeyArgument([controlToken("expandafter"), controlToken("baren@expNV"),
                                          controlToken("expandafter"), controlToken("unexpanded"),
                                          controlToken("csname")] + arg + [controlToken("endcsname")])
            case ("N", "c"):
                call += [controlToken("expandafter"), controlToken("noexpand"), controlToken("csname")] +
                        arg + [controlToken("endcsname")]
            default: throw fail("Unsupported expl3 variant: " + String(bases) + " to " + String(prefix))
            }
        }
        // x expansion uses an actual expanded definition with TeX scope. This keeps
        // assignment hooks, parameter markers, and the saved expansion token
        // list observable; e expansion remains fully expandable.
        let usesDefinition = prefix[...last].contains("x")
        let body = [controlToken(usesDefinition ? "use:x" : "expanded")] + braceKeyArgument(call)
        let adapter = TeXMacro(prefix: [], delimiters: Array(repeating: [], count: last + 2), body: body,
                               optionalFirst: nil, isLong: true, isProtected: usesDefinition)
        assign(name.symbol, .macro(adapter), global: true)
    }
}
