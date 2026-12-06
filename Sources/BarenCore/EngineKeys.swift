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
    var choiceRestoration: [TeXToken]?
}

struct FormatKey {
    enum Action {
        case code(TeXMacro)
        case unknown(TeXMacro)
        case lockedLoad
        case tokenList(TeXToken, global: Bool)
        case choice
        case invalidChoice
        case invalidBoolean
        case indexedChoice([TeXToken], Int64, TeXMacro)
    }
    var action: Action?
    var canonicalPath: String?
    var isChoice = false
    var fallback: [TeXToken]?
    var hasBooleanDefault = false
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
        return state.formatKeys[path.storageModule]?[path.key]
    }

    func expandFormatKeyExistence() throws {
        // l3keys trims and stringifies n arguments without expanding them.
        // Its public ne variant expands only the second argument first.
        let module = try spellTokens(argument())
        let name = try spellTokens(argument())
        let path = keyPath(module: "", name: module + "/" + name)
        let key = state.formatKeys[path.storageModule]?[path.key]
        let exists = key?.action != nil && key?.canonicalPath == path.full
        try push([controlToken(exists ? "use_i:nn" : "use_ii:nn")])
    }

    private func keyPath(module: String, name: String) -> (module: String, key: String, full: String, storageModule: String) {
        let path = (module.isEmpty ? name : module + "/" + name)
            .split(separator: "/", omittingEmptySubsequences: false).map { trimTeXWhitespace($0, includeNewlines: false) }
        let parent = path.dropLast().joined(separator: "/")
        // Keep a root key and a leading-slash key in distinct namespaces.
        // Both have an empty parent string, but only the latter has a slash.
        let storage = path.count > 1 ? "/" + parent : ""
        return (parent, path.last ?? "", path.joined(separator: "/"), storage)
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

    func readFormatKeys(declare: Bool, explicitModule: Bool, knownOnly: Bool, restoreListContext: Bool = true) throws {
        let module = try explicitModule ? spellTokens(expandList(argument())) : optionKeyModule()
        let fields = splitKeys(try argument(), on: ",")
        if !declare, try keyCollectionMode() {
            throw fail("Ordinary key-list application nested within returned-key collection is unsupported")
        }
        if afterAssignmentToken != nil {
            // Preserve the established, specific boundaries while refusing
            // code-only lists before their first modeled state mutation.
            var reason = "modeled key lists"
            if let first = fields.first(where: { !$0.isEmpty }) {
                let (name, _) = try parseKeyField(first)
                if declare {
                    let property = name.split(separator: ".").last.map(String.init) ?? ""
                    if property == "undefine:" { reason = "key deletion" }
                    else if property.hasPrefix("tl_") || property == "store" { reason = "token-list key declaration" }
                    else if property.hasPrefix("bool_") || property.hasPrefix("legacy_if_") || property == "if" || property == "ifnot" {
                        reason = "boolean key declaration"
                    }
                } else if let key = formatKey(module: module, name: name), case .tokenList? = key.action {
                    reason = "token-list key application"
                }
            }
            throw fail("Pending afterassignment is unsupported for " + reason)
        }
        var calls: [TeXToken] = []
        for tokens in fields where !tokens.isEmpty {
            if declare {
                calls += [controlToken("baren@definekey")] + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(tokens)
            } else {
                let (name, value) = try parseKeyField(tokens)
                calls += keyApplication(module: module, name: name, rawValue: value, knownOnly: knownOnly, restoreContext: false)
            }
            guard calls.count <= 250_000 else { throw fail("Key list exceeds token limit") }
        }
        if restoreListContext {
            // The original restores the list's choice index once, using the
            // current public integer setter after all key callbacks return.
            keyContexts.append(FormatKeyContext(meanings: FormatKeyContext.variables.map { state.definitions[.control($0)] },
                                                choiceIndex: state.counts[39] ?? 0,
                                                choiceRestoration: try expandList([controlToken("int_use:N"), controlToken("l_keys_choice_int")], use: .macroReplacement)))
            try push([controlToken("baren@restorekey")])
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
        state.formatKeys[path.storageModule, default: [:]][path.key, default: FormatKey()].action = .tokenList(target, global: global)
        state.formatKeys[path.storageModule]?[path.key]?.canonicalPath = path.full
    }

    func registerBooleanKey() throws {
        let flags = try textArg()
        let target = try nonspace("boolean key target")
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for boolean key registration")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        var key = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        key.canonicalPath = path.full
        let children = try initializeChoiceKey(&key, module: "", name: path.full)
        for flag in [true, false] {
            let value = flag != flags.contains("i")
            let setter = "bool_" + (flags.contains("g") ? "g" : "")
                + "set_" + (value ? "true" : "false") + ":N"
            setChoiceAction(.code(try keyMacro([controlToken(setter), target])),
                            module: children, name: flag ? "true" : "false")
        }
        setChoiceAction(.invalidBoolean, module: children, name: "unknown")
        key.fallback = symbolList("true", point)
        key.hasBooleanDefault = true
        if key.valueRule == "required" { key.valueRule = "optional" }
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
        // The generated implicit value has an ordinary TeX meaning, so the
        // current default lookup and equality setter observe later changes.
        try push([controlToken("__baren_keys_boolean_default:")])
    }

    func registerTypedVariableKey() throws {
        let type = try textArg(), global = try textArg() == "1"
        let target = try nonspace("typed key target")
        guard ["int", "dim", "muskip", "skip", "fp", "clist"].contains(type) else {
            throw fail("Unsupported typed key variable: " + type)
        }
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for typed key registration")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        let parameter = TeXToken(symbol: .character("#", 6), point: point)
        let index = TeXToken(symbol: .character("1", 12), point: point)
        let setter = controlToken(type + "_" + (global ? "g" : "") + "set:Nn")
        var key = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        key.canonicalPath = path.full
        key.action = .code(try keyMacro([setter, target] + braceKeyArgument([parameter, index])))
        if type != "clist" { key.valueRule = "required" }
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
    }

    func lockLoadKeys(_ module: String) {
        for name in state.loadKeysByDeclarationModule[module] ?? [] {
            let path = keyPath(module: module, name: name)
            state.formatKeys[path.storageModule]?[path.key]?.action = .lockedLoad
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

    func keyApplication(module: String, name: String, rawValue: [TeXToken]?, knownOnly: Bool = false, restoreContext: Bool = true) -> [TeXToken] {
        [controlToken(knownOnly ? "baren@applyknownkey" : "baren@applykey")] + braceKeyArgument(symbolList(module, point)) +
            braceKeyArgument(symbolList(name, point)) + braceKeyArgument(symbolList(rawValue == nil ? "0" : "1", point)) +
            braceKeyArgument(rawValue.map(keyValue) ?? []) + braceKeyArgument(symbolList(restoreContext ? "1" : "0", point))
    }

    func declareUnknownKeyHandler() throws {
        let module = try optionKeyModule(), body = try argument()
        try validateBody(body, parameters: 2)
        let macro = TeXMacro(prefix: [], delimiters: [[], []], body: body, optionalFirst: nil, isLong: true)
        let path = keyPath(module: module, name: "unknown")
        state.formatKeys[path.storageModule, default: [:]][path.key, default: FormatKey()].action = .unknown(macro)
        state.formatKeys[path.storageModule]?[path.key]?.canonicalPath = path.full
    }

    private func defineKey(module: String, name: String, property: String, raw: [TeXToken]?) throws {
        guard !name.isEmpty else { throw fail("Empty key name") }
        let path = keyPath(module: module, name: name)
        var key = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        key.canonicalPath = path.full
        let value = keyValue(raw ?? [])
        var afterDefinition: [TeXToken] = []
        switch property {
        case "undefine:":
            guard raw == nil else { throw fail("undefine: does not take a value") }
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for key deletion")
            }
            // l3keys deletes the code, default and validation metadata for
            // this exact key. Child keys remain independent definitions.
            state.formatKeys[path.storageModule]?.removeValue(forKey: path.key)
            // Generated boolean defaults are ordinary, locally scoped TeX
            // meanings. Delete them through the original local helper.
            try push([controlToken("__keys_cs_undefine:c")]
                + braceKeyArgument([controlToken("c__keys_default_root_str")] + symbolList(path.full, point)))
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
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for boolean key declaration")
            }
            let children = try initializeChoiceKey(&key, module: module, name: name)
            let inverse = property == "ifnot" || property.contains("_inverse")
            for flag in [true, false] {
                let setter = "legacy_if_" + (property.contains("_gset") ? "g" : "")
                    + "set_" + (flag != inverse ? "true" : "false") + ":n"
                setChoiceAction(.code(try keyMacro([controlToken(setter)] + braceKeyArgument(value))),
                                module: children, name: flag ? "true" : "false")
            }
            setChoiceAction(.invalidBoolean, module: children, name: "unknown")
            key.fallback = symbolList("true", point)
            key.hasBooleanDefault = false
            let targetName = symbolList("if", point) + value
            // Legacy keys install their child code before calling newif.
            afterDefinition = [controlToken("cs_if_exist:cF")] + braceKeyArgument(targetName)
                + braceKeyArgument([controlToken("exp_args:Nc"), controlToken("newif")] + braceKeyArgument(targetName))
        case "tl_set:N", "tl_gset:N", "tl_set:c", "tl_gset:c", "store":
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for token-list key declaration")
            }
            if !keyContexts.isEmpty {
                keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true
            }
            let fullPath = path.full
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
        case "int_set:N", "int_gset:N", "int_set:c", "int_gset:c",
             "dim_set:N", "dim_gset:N", "dim_set:c", "dim_gset:c",
             "muskip_set:N", "muskip_gset:N", "muskip_set:c", "muskip_gset:c",
             "skip_set:N", "skip_gset:N", "skip_set:c", "skip_gset:c",
             "fp_set:N", "fp_gset:N", "fp_set:c", "fp_gset:c",
             "clist_set:N", "clist_gset:N", "clist_set:c", "clist_gset:c":
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for typed key declaration")
            }
            let type = String(property.prefix { $0 != "_" })
            if !keyContexts.isEmpty {
                keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true
            }
            setTokenMacro("l_keys_path_str", symbolList(path.full, point))
            setTokenMacro("l_keys_path_tl", symbolList(path.full, point))
            let target: TeXToken
            if property.hasSuffix(":c") {
                target = try scanArgument(value + [controlToken("endcsname")]) {
                    let token = try scanControlName(deferBranchAt: nil)
                    guard try self.raw() == nil else { throw fail("Unexpected token after typed key name") }
                    return token
                }
                if !isDefined(target.symbol) {
                    assign(target.symbol, .alias(.control("relax")), global: false, applyingGlobalDefinitions: false)
                }
            } else {
                guard value.count == 1 else { throw fail("A typed key variable must be one token") }
                target = value[0]
            }
            // Existence tests and constructors run before the new key is
            // installed. They remain ordinary, replaceable public functions.
            let create = [controlToken(type + "_if_exist:NF"), target]
                + braceKeyArgument([controlToken(type + "_new:N"), target])
            let register = [controlToken("baren@definetypedkey")]
                + braceKeyArgument(symbolList(type, point))
                + braceKeyArgument(symbolList(property.contains("_gset:") ? "1" : "0", point)) + [target]
            try push(create + register)
            return
        case "bool_set:N", "bool_gset:N", "bool_set_inverse:N", "bool_gset_inverse:N":
            guard value.count == 1 else { throw fail("A key variable must be one control sequence") }
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for boolean key declaration")
            }
            let target = value[0]
            _ = try definitionTarget(target)
            if !keyContexts.isEmpty {
                keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true
            }
            setTokenMacro("l_keys_path_str", symbolList(path.full, point))
            setTokenMacro("l_keys_path_tl", symbolList(path.full, point))
            // Constructors and existence helpers are ordinary replaceable
            // functions. The old key stays visible until they return.
            let create = [controlToken("bool_if_exist:NF"), target]
                + braceKeyArgument([controlToken("bool_new:N"), target])
            let flags = (property.hasPrefix("bool_gset") ? "g" : "")
                + (property.contains("_inverse:") ? "i" : "")
            let register = [controlToken("baren@defineboolkey")]
                + braceKeyArgument(symbolList(flags, point)) + [target]
            try push(create + register)
            return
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
            let call = [controlToken("baren@setmetakeys")] + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(value)
            key.action = .code(try keyMacro(call))
        case "initial:n":
            // Its code executes before the next declaration, which can redefine this very key.
            try push(keyApplication(module: module, name: name, rawValue: raw, restoreContext: false))
            return
        case "default:n", "default":
            key.fallback = value
            key.hasBooleanDefault = false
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
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
        try push(afterDefinition)
    }

    private func initializeChoiceKey(_ key: inout FormatKey, module: String, name: String) throws -> String {
        let path = keyPath(module: module, name: name)
        let parent = keyPath(module: "", name: path.module)
        guard state.formatKeys[parent.storageModule]?[parent.key]?.isChoice != true else {
            throw fail("Nested choice key: " + name)
        }
        key.action = .choice
        key.isChoice = true
        setChoiceAction(.invalidChoice, module: path.full, name: "unknown")
        return path.full
    }

    private func setChoiceAction(_ action: FormatKey.Action, module: String, name: String) {
        let path = keyPath(module: module, name: name)
        var child = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        child.action = action
        child.canonicalPath = path.full
        state.formatKeys[path.storageModule, default: [:]][path.key] = child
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
        if let restoration = context.choiceRestoration {
            try push([controlToken("int_set:Nn"), controlToken("l_keys_choice_int")]
                + braceKeyArgument(restoration))
        } else {
            try writeCount(39, value: context.choiceIndex, global: false)
        }
    }

    func applyFormatKey(knownOnly: Bool) throws {
        let module = try textArg(), name = try textArg(), specified = try textArg() == "1"
        let supplied = try argument(), restoreContext = try textArg() == "1"
        let path = keyPath(module: module, name: name)
        let keys = state.formatKeys[path.storageModule]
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
        if restoreContext {
            keyContexts.append(FormatKeyContext(meanings: FormatKeyContext.variables.map { state.definitions[.control($0)] },
                                                choiceIndex: state.counts[39] ?? 0))
            try push([controlToken("baren@restorekey")])
        }
        let keyString = symbolList(path.key, point)
        setTokenMacro("l_keys_key_str", keyString)
        setTokenMacro("l_keys_key_tl", keyString)
        let fullPath = path.full
        setTokenMacro("l_keys_path_str", symbolList(fullPath, point))
        setTokenMacro("l_keys_value_tl", value.flatMap { $0.symbol.category == 6 ? [$0, $0] : [$0] })
        // l3keys executes a choice child with the parent key's public context.
        // #1 receives the original tokens, including in a custom unknown arm.
        try runFormatKeyAction(action, module: module, name: name, fullPath: fullPath, keyString: keyString, value: value, hasContext: !keyContexts.isEmpty)
    }

    private func keyCollectionMode() throws -> Bool {
        let token = controlToken("l__keys_only_known_bool")
        guard isDefined(token.symbol) else { return false }
        return try scanArgument([token]) { try integer() } != 0
    }

    func readMetaFormatKeys() throws {
        if try keyCollectionMode() {
            let module = try argument(), values = try argument()
            // A meta key inherits its caller's collection and relative-path
            // state. It does not start a new public key-list transaction.
            try push([controlToken("__keys_set:nn")] + braceKeyArgument(module) + braceKeyArgument(values))
        } else {
            guard state.globalDefinitions == 0 else {
                throw fail("Nonzero globaldefs is unsupported for the modeled format command \\baren@setmetakeys")
            }
            try readFormatKeys(declare: false, explicitModule: true, knownOnly: false, restoreListContext: false)
        }
    }

    func prepareKnownKeyDefault() throws {
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        let key = state.formatKeys[path.storageModule]?[path.key]
        if key?.hasBooleanDefault != true && (key?.fallback != nil || isDefined(.control("key default > " + path.full))) {
            throw fail("Default-valued keys are unsupported by returned-key collection")
        }
    }

    func executePreparedKnownKey() throws {
        let fullPath = try textValue([controlToken("l_keys_path_str")])
        let path = keyPath(module: "", name: fullPath)
        guard let key = state.formatKeys[path.storageModule]?[path.key], let action = key.action else {
            try push([controlToken("__keys_store_unused:")])
            return
        }
        let noValue = try scanArgument([controlToken("l__keys_no_value_bool")]) { try integer() } != 0
        guard key.usage != "preamble" || !document else { throw fail("Key used outside its allowed phase: " + path.key) }
        guard (!noValue || key.valueRule != "required") && (noValue || key.valueRule != "forbidden") else {
            throw fail("Invalid value for key: " + path.key)
        }
        let value = try explVariableValue(controlToken("l_keys_value_tl"))
        try runFormatKeyAction(action, module: path.module, name: path.key, fullPath: path.full,
                               keyString: symbolList(path.key, point), value: value, hasContext: false)
    }

    private func runFormatKeyAction(_ action: FormatKey.Action, module: String, name: String, fullPath: String,
                                    keyString: [TeXToken], value: [TeXToken], hasContext: Bool) throws {
        var chosen = action
        if case .choice = action {
            let spelling = try spellTokens(value)
            guard let selected = formatKey(module: fullPath, name: spelling)?.action
                    ?? formatKey(module: fullPath, name: "unknown")?.action else {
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
            if hasContext { keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true }
            // Keep the declaration's target token and look up the current
            // setter at use time, as the original generated key code does.
            try push([controlToken(global ? "tl_gset:Nn" : "tl_set:Nn"), target] + braceKeyArgument(value))
        case .invalidBoolean:
            throw fail("Invalid boolean key value: " + (try textValue(value)))
        case .invalidChoice:
            throw fail("Unsupported choice for " + name + ": " + (try textValue(value)))
        case .indexedChoice(let choice, let index, let code):
            let setup = [controlToken("tl_set:Nn"), controlToken("l_keys_choice_tl")] + braceKeyArgument(choice)
                + [controlToken("int_set:Nn"), controlToken("l_keys_choice_int")] + braceKeyArgument(symbolList(String(index), point))
            try push(setup + replacingParameters(in: code.body, arguments: [choice]))
        case .code(let code):
            try push(braceKeyArgument(value)); try macroCall(code)
        }
    }
}
