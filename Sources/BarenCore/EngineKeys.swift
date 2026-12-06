// Key values retain TeX tokens. Commas and equals signs inside a balanced
// group belong to the value and a .code:n replacement runs only on assignment.
struct FormatKeyContext {
    // l3keys restores these temporaries after an assignment without undoing
    // ordinary assignments made by user code in the same TeX group.
    static let variables = ["l_keys_choice_tl", "l_keys_key_str", "l_keys_key_tl",
                            "l_keys_path_str", "l_keys_path_tl", "l_keys_value_tl"]
    let meanings: [TeXMeaning?]
    let choiceIndex: Int64
    var rejectPendingAssignmentHook = false
}

struct FormatKey {
    enum Action {
        case code(TeXMacro)
        case unknown(TeXMacro)
        case lockedLoad
        case tokenList(TeXToken, global: Bool)
        case fixedBoolean(TeXSymbol, value: Bool, global: Bool, legacy: Bool)
        case choice
        case invalidChoice
        case invalidBoolean
        case indexedChoice([TeXToken], Int64, TeXMacro)
    }
    var action: Action?
    var canonicalPath: String?
    var isChoice = false
    var fallback: [TeXToken]?
    var valueRule = "optional"
    var usage = "general"
}

extension EngineJob {
    func splitKeys(_ tokens: [TeXToken], on separator: String, once: Bool = false, trim: Bool = true) -> [[TeXToken]] {
        var parts: [[TeXToken]] = [[]]
        var depth = 0
        for token in tokens {
            if depth == 0 && token.symbol.literal == separator && token.symbol.category == 12 && (!once || parts.count == 1) {
                parts.append([])
                continue
            }
            parts[parts.count - 1].append(token)
            if token.symbol.category == 1 { depth += 1 }
            if token.symbol.category == 2 { depth -= 1 }
        }
        guard trim else { return parts }
        return parts.map { part in
            guard let first = part.firstIndex(where: { $0.symbol.category != 10 }),
                  let last = part.lastIndex(where: { $0.symbol.category != 10 }) else { return [] }
            return Array(part[first...last])
        }
    }

    func keyValue(_ tokens: [TeXToken]) -> [TeXToken] {
        guard tokens.first?.symbol.category == 1, tokens.last?.symbol.category == 2 else { return tokens }
        var level = 0
        for token in tokens.dropLast() {
            if token.symbol.category == 1 { level += 1 }
            if token.symbol.category == 2 { level -= 1 }
            if level == 0 { return tokens }
        }
        return Array(tokens.dropFirst().dropLast())
    }

    func formatKey(module: String, name: String) -> FormatKey? {
        let path = keyPath(module: module, name: name)
        return state.formatKeys[path.module]?[path.key]
    }

    func expandFormatKeyExistence() throws {
        // l3keys trims and stringifies n arguments without expanding them.
        // Its public ne variant expands only the second argument first.
        let module = try spellTokens(argument())
        let name = try spellTokens(argument())
        let path = keyPath(module: "", name: module + "/" + name)
        let key = state.formatKeys[path.module]?[path.key]
        let exists = key?.action != nil && key?.canonicalPath == path.full
        try push([controlToken(exists ? "use_i:nn" : "use_ii:nn")])
    }

    private func keyPath(module: String, name: String) -> (module: String, key: String, full: String) {
        let path = (module.isEmpty ? name : module + "/" + name)
            .split(separator: "/", omittingEmptySubsequences: false).map { trimTeXWhitespace($0, includeNewlines: false) }
        return (path.dropLast().joined(separator: "/"), path.last ?? "", path.joined(separator: "/"))
    }

    private func keyMacro(_ body: [TeXToken]) throws -> TeXMacro {
        try validateBody(body, parameters: 1)
        return TeXMacro(prefix: [], delimiters: [[]], body: body, optionalFirst: nil, isLong: true)
    }

    func braceKeyArgument(_ contents: [TeXToken]) -> [TeXToken] {
        [TeXToken(symbol: .character("{", 1), point: point)] + contents +
        [TeXToken(symbol: .character("}", 2), point: point)]
    }

    func mapCommaList(stored: Bool = false, assignVariable: Bool = false) throws {
        // A clist variable already holds normalized comma-delimited items.
        // As in l3clist, only literal n input undergoes trim and empty removal.
        let list = try stored ? explVariableValue(nonspace("comma-list variable")) : argument()
        let fields = list.isEmpty ? [] : splitKeys(list, on: ",", trim: !stored)
        let variable = try assignVariable ? nonspace("comma-list mapping variable") : nil
        if let variable { _ = try definitionTarget(variable) }
        let body = try argument()
        if variable == nil { try validateBody(body, parameters: 1) }
        var work: [TeXToken] = []
        for field in fields where stored || !field.isEmpty {
            if let variable {
                work += [controlToken("tl_set:Nn"), variable] + braceKeyArgument(keyValue(field)) + body
            } else {
                work += try replacingParameters(in: body, arguments: [keyValue(field)])
            }
            guard work.count <= 250_000 else { throw fail("Comma-list mapping exceeds token limit") }
        }
        try push(work)
    }

    func readFormatKeys(declare: Bool, explicitModule: Bool, knownOnly: Bool) throws {
        let module = try explicitModule ? spellTokens(expandList(argument())) : optionKeyModule()
        let fields = splitKeys(try argument(), on: ",")
        var calls: [TeXToken] = []
        for tokens in fields where !tokens.isEmpty {
            if declare {
                calls += [controlToken("baren@definekey")] + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(tokens)
            } else {
                let (name, value) = try parseKeyField(tokens)
                calls += keyApplication(module: module, name: name, rawValue: value, knownOnly: knownOnly)
            }
            guard calls.count <= 250_000 else { throw fail("Key list exceeds token limit") }
        }
        try push(calls)
    }

    func defineFormatKey() throws {
        let module = try textArg()
        let (name, value) = try parseKeyField(argument())
        guard let dot = name.lastIndex(of: ".") else { throw fail("Missing key property or value: " + name) }
        let key = trimTeXWhitespace(name[..<dot], includeNewlines: false)
        let property = String(name[name.index(after: dot)...])
        guard value != nil || property == "pass-to-packages" || property == "choice:" || property == "undefine:" else {
            throw fail("Missing key property value: " + name)
        }
        try defineKey(module: module, name: key, property: property, raw: value)
    }

    func registerTokenListKey() throws {
        let global = try textArg() == "1"
        let target = try nonspace("token-list key target")
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for token-list key registration")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        // Initialization may call user code, including the previous definition
        // of this key. Install the new action only after that code returns.
        state.formatKeys[path.module, default: [:]][path.key, default: FormatKey()].action = .tokenList(target, global: global)
        state.formatKeys[path.module]?[path.key]?.canonicalPath = path.full
    }

    func lockLoadKeys(_ module: String) {
        for name in state.loadKeysByDeclarationModule[module] ?? [] {
            let path = keyPath(module: module, name: name)
            state.formatKeys[path.module]?[path.key]?.action = .lockedLoad
        }
    }

    func optionKeyModule() throws -> String {
        try option().map { try spellTokens(expandList($0)) } ?? loader.stack.last?.basename ?? ""
    }

    func parseKeyField(_ tokens: [TeXToken]) throws -> (String, [TeXToken]?) {
        let pair = splitKeys(tokens, on: "=", once: true)
        let name = try trimTeXWhitespace(spellTokens(keyValue(pair[0]))[...], includeNewlines: false)
        return (name, pair.count == 2 ? pair[1] : nil)
    }

    func keyApplication(module: String, name: String, rawValue: [TeXToken]?, knownOnly: Bool = false) -> [TeXToken] {
        [controlToken(knownOnly ? "baren@applyknownkey" : "baren@applykey")] + braceKeyArgument(symbolList(module, point)) +
            braceKeyArgument(symbolList(name, point)) + braceKeyArgument(symbolList(rawValue == nil ? "0" : "1", point)) +
            braceKeyArgument(rawValue.map(keyValue) ?? [])
    }

    func declareUnknownKeyHandler() throws {
        let module = try optionKeyModule(), body = try argument()
        try validateBody(body, parameters: 2)
        let macro = TeXMacro(prefix: [], delimiters: [[], []], body: body, optionalFirst: nil, isLong: true)
        let path = keyPath(module: module, name: "unknown")
        state.formatKeys[path.module, default: [:]][path.key, default: FormatKey()].action = .unknown(macro)
        state.formatKeys[path.module]?[path.key]?.canonicalPath = path.full
    }

    private func defineKey(module: String, name: String, property: String, raw: [TeXToken]?) throws {
        guard !name.isEmpty else { throw fail("Empty key name") }
        let path = keyPath(module: module, name: name)
        var key = state.formatKeys[path.module]?[path.key] ?? FormatKey()
        key.canonicalPath = path.full
        let value = keyValue(raw ?? [])
        switch property {
        case "undefine:":
            guard raw == nil else { throw fail("undefine: does not take a value") }
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for key deletion")
            }
            // l3keys deletes the code, default and validation metadata for
            // this exact key. Child keys remain independent definitions.
            state.formatKeys[path.module]?.removeValue(forKey: path.key)
            return
        case "code:n", "code":
            key.action = .code(try keyMacro(value))
        case "pass-to-packages":
            let flag = try raw == nil ? "true" : textValue(value)
            guard ["true", "false"].contains(flag) else { throw fail("Invalid pass-to-packages value: " + flag) }
            // The kernel shares this list across class and package modules.
            if flag == "true" { state.keysPassedToPackages.insert(path.key) }
            else { state.keysPassedToPackages.remove(path.key) }
        case "if", "ifnot", "legacy_if_set:n", "legacy_if_gset:n", "legacy_if_set_inverse:n", "legacy_if_gset_inverse:n":
            let suffix = try textValue(value)
            let target = TeXSymbol.control("if" + suffix)
            if !isDefined(target) {
                assign(target, .alias(.control("iffalse")), global: false)
                for flag in ["true", "false"] {
                    setTokenMacro(suffix + flag, [controlToken("let"), controlToken("if" + suffix), controlToken("if" + flag)])
                }
            }
            let children = try initializeChoiceKey(&key, module: module, name: name)
            let inverse = property == "ifnot" || property.contains("_inverse")
            for flag in [true, false] {
                setChoiceAction(.fixedBoolean(target, value: flag != inverse,
                    global: property.contains("_gset"), legacy: true),
                    module: children, name: flag ? "true" : "false")
            }
            setChoiceAction(.invalidBoolean, module: children, name: "unknown")
            key.fallback = symbolList("true", point)
        case "tl_set:N", "tl_gset:N", "tl_set:c", "tl_gset:c", "store":
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for token-list key declaration")
            }
            keyContexts.append(FormatKeyContext(meanings: FormatKeyContext.variables.map { state.definitions[.control($0)] },
                                                choiceIndex: state.counts[39] ?? 0, rejectPendingAssignmentHook: true))
            try push([controlToken("baren@restorekey")])
            let fullPath = path.module.isEmpty ? path.key : path.module + "/" + path.key
            // A constructor sees the declaration path. Other public key
            // context values retain their enclosing values during definition.
            setTokenMacro("l_keys_path_str", symbolList(fullPath, point))
            setTokenMacro("l_keys_path_tl", symbolList(fullPath, point))
            let target: TeXToken
            if property.hasSuffix(":c") {
                target = try scanArgument(value + [controlToken("endcsname")]) {
                    let token = try scanControlName(deferBranchAt: nil)
                    guard try self.raw() == nil else { throw fail("Unexpected token after token-list key name") }
                    return token
                }
                if !isDefined(target.symbol) {
                    assign(target.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
                }
            } else {
                guard value.count == 1 else { throw fail("A token-list key variable must be one token") }
                // The original N property stores its token without requiring a
                // control sequence until the key is actually assigned.
                target = value[0]
            }
            let create = [controlToken("tl_if_exist:NF"), target] +
                braceKeyArgument([controlToken("tl_new:N"), target])
            let register = [controlToken("baren@definetlkey")] +
                braceKeyArgument(symbolList(property.hasPrefix("tl_gset") ? "1" : "0", point)) + [target]
            try push(create + register)
            return
        case "bool_set:N", "bool_gset:N", "bool_set_inverse:N", "bool_gset_inverse:N":
            guard value.count == 1 else { throw fail("A key variable must be one control sequence") }
            let target = try definitionTarget(value[0])
            if !isDefined(target) { assign(target, .characterConstant(0), global: true) }
            let children = try initializeChoiceKey(&key, module: module, name: name)
            for flag in [true, false] {
                setChoiceAction(.fixedBoolean(target, value: flag != property.contains("_inverse:"),
                    global: property.hasPrefix("bool_gset"), legacy: false),
                    module: children, name: flag ? "true" : "false")
            }
            setChoiceAction(.invalidBoolean, module: children, name: "unknown")
            key.fallback = symbolList("true", point)
        case "choice:":
            guard raw == nil else { throw fail("choice: does not take a value") }
            _ = try initializeChoiceKey(&key, module: module, name: name)
        case "choices:nn":
            let (choices, code) = try scanArgument(raw ?? []) { (try argument(), try argument()) }
            let children = try initializeChoiceKey(&key, module: module, name: name)
            let macro = try keyMacro(code)
            for (index, field) in splitKeys(choices, on: ",").filter({ !$0.isEmpty }).enumerated() {
                let item = keyValue(field)
                setChoiceAction(.indexedChoice(item, Int64(index + 1), macro),
                    module: children, name: try spellTokens(item))
            }
        case "meta:n":
            let call = [controlToken("baren@setkeys")] + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(value)
            key.action = .code(try keyMacro(call))
        case "initial:n":
            // Its code executes before the next declaration, which can redefine this very key.
            try push(keyApplication(module: module, name: name, rawValue: raw))
            return
        case "default:n", "default":
            key.fallback = value
        case "value_forbidden:n", "value_required:n":
            let flag = try textValue(value)
            guard ["true", "false"].contains(flag) else { throw fail("Invalid key property boolean") }
            key.valueRule = flag == "false" ? "optional" : (property == "value_forbidden:n" ? "forbidden" : "required")
        case "usage", "usage:n":
            let usage = try textValue(value)
            guard ["general", "load", "preamble"].contains(usage) else { throw fail("Unknown key usage: " + usage) }
            key.usage = usage
            if usage == "load" { state.loadKeysByDeclarationModule[module, default: []].insert(name) }
            else { state.loadKeysByDeclarationModule[module]?.remove(name) }
        default: throw fail("Unsupported key property: " + property)
        }
        state.formatKeys[path.module, default: [:]][path.key] = key
    }

    private func initializeChoiceKey(_ key: inout FormatKey, module: String, name: String) throws -> String {
        let path = keyPath(module: module, name: name)
        let parent = keyPath(module: "", name: path.module)
        guard state.formatKeys[parent.module]?[parent.key]?.isChoice != true else {
            throw fail("Nested choice key: " + name)
        }
        key.action = .choice
        key.isChoice = true
        setChoiceAction(.invalidChoice, module: path.full, name: "unknown")
        return path.full
    }

    private func setChoiceAction(_ action: FormatKey.Action, module: String, name: String) {
        let path = keyPath(module: module, name: name)
        var child = state.formatKeys[path.module]?[path.key] ?? FormatKey()
        child.action = action
        child.canonicalPath = path.full
        state.formatKeys[path.module, default: [:]][path.key] = child
    }

    func restoreKeyContext() throws {
        guard let context = keyContexts.last else { throw fail("Missing key execution context") }
        guard !context.rejectPendingAssignmentHook || afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for token-list key context restoration")
        }
        keyContexts.removeLast()
        for (name, meaning) in zip(FormatKeyContext.variables, context.meanings) {
            state.definitions[.control(name)] = meaning
        }
        try writeCount(39, value: context.choiceIndex, global: false)
    }

    func applyFormatKey(knownOnly: Bool) throws {
        let module = try textArg(), name = try textArg(), specified = try textArg() == "1"
        let supplied = try argument()
        let path = keyPath(module: module, name: name)
        let keys = state.formatKeys[path.module]
        let known = keys?[path.key]?.action != nil
        if knownOnly && !known { return }
        let key = known ? keys?[path.key] : keys?["unknown"]
        guard let key, let action = key.action else {
            throw fail("Unknown key: " + module + "/" + name)
        }
        guard key.usage != "preamble" || !document else { throw fail("Key used outside its allowed phase: " + name) }
        guard !known || ((specified || key.valueRule != "required") && (!specified || key.valueRule != "forbidden")) else {
            throw fail("Invalid value for key: " + name)
        }
        let value = specified ? supplied : key.fallback ?? []
        keyContexts.append(FormatKeyContext(meanings: FormatKeyContext.variables.map { state.definitions[.control($0)] },
                                            choiceIndex: state.counts[39] ?? 0))
        try push([controlToken("baren@restorekey")])
        let keyString = symbolList(path.key, point)
        setTokenMacro("l_keys_key_str", keyString)
        setTokenMacro("l_keys_key_tl", keyString)
        let fullPath = path.module.isEmpty ? path.key : path.module + "/" + path.key
        setTokenMacro("l_keys_path_str", symbolList(fullPath, point))
        setTokenMacro("l_keys_value_tl", value.flatMap { $0.symbol.category == 6 ? [$0, $0] : [$0] })
        // l3keys executes a choice child with the parent key's public context.
        // #1 receives the original tokens, including in a custom unknown arm.
        var chosen = action
        if case .choice = action {
            let spelling = try textValue(value)
            let children = state.formatKeys[fullPath]
            guard let selected = children?[spelling]?.action ?? children?["unknown"]?.action else {
                throw fail("Unsupported choice for " + name + ": " + spelling)
            }
            chosen = selected
        }
        switch chosen {
        case .choice: throw fail("Nested choice key: " + name)
        case .unknown(let code):
            try push(braceKeyArgument(keyString) + braceKeyArgument(value))
            try macroCall(code)
        case .lockedLoad:
            if loader.keyProcessingDepth > 0 {
                messages.append("Package " + module + " has already been loaded: ignoring load-time option " + name)
            } else { throw fail("Key used outside its allowed phase: " + name) }
        case .tokenList(let target, let global):
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for token-list key application")
            }
            keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true
            // Keep the declaration's target token and look up the current
            // setter at use time, as the original generated key code does.
            try push([controlToken(global ? "tl_gset:Nn" : "tl_set:Nn"), target] + braceKeyArgument(value))
        case .fixedBoolean(let target, let value, let global, let legacy):
            if legacy { assign(target, .alias(.control(value ? "iftrue" : "iffalse")), global: global) }
            else { assign(target, .characterConstant(value ? 1 : 0), global: global) }
        case .invalidBoolean:
            throw fail("Invalid boolean key value: " + (try textValue(value)))
        case .invalidChoice:
            throw fail("Unsupported choice for " + name + ": " + (try textValue(value)))
        case .indexedChoice(let choice, let index, let code):
            setTokenMacro("l_keys_choice_tl", choice)
            try writeCount(39, value: index, global: false)
            try push(braceKeyArgument(choice)); try macroCall(code)
        case .code(let code):
            try push(braceKeyArgument(value)); try macroCall(code)
        }
    }
}
