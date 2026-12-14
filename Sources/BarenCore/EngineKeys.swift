// Key values retain TeX tokens. Commas and equals signs inside a balanced
// group belong to the value and a .code:n replacement runs only on assignment.
struct FormatKeyContext {
    // l3keys restores these temporaries after an assignment without undoing
    // ordinary assignments made by user code in the same TeX group.
    static let variables = ["l_keys_choice_tl", "l_keys_key_str", "l_keys_key_tl",
                            "l_keys_path_str", "l_keys_path_tl", "l_keys_value_tl", "l__keys_inherit_str"]
    let meanings: [TeXMeaning?]
    let choiceIndex: Int64
    var rejectPendingAssignmentHook = false
    var choiceRestoration: [TeXToken]?
}

struct FormatKey {
    enum Action {
        case code(TeXMacro)
        case controlSequence(String)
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
    var checksSetterHook = false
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
        var key = state.formatKeys[path.storageModule]?[path.key]
        let codeName = "key code > " + path.full
        let token = controlToken(codeName)
        let defined = isDefined(token.symbol) && primitiveName(token) != "relax"
        switch key?.action {
        case .lockedLoad?, .unknown?: break
        default:
            if defined {
                if key == nil { key = FormatKey(canonicalPath: path.full) }
                key?.action = .controlSequence(codeName)
            } else if case .controlSequence? = key?.action {
                key?.action = nil
            }
        }
        return key
    }

    func expandFormatKeyExistence() throws {
        // l3keys trims and stringifies n arguments without expanding them.
        // Its public ne variant expands only the second argument first.
        let module = try spellTokens(argument())
        let name = try spellTokens(argument())
        let path = keyPath(module: "", name: module + "/" + name)
        let key = state.formatKeys[path.storageModule]?[path.key]
        // Kernel-only load locks and two-argument unknown handlers retain
        // native actions. Ordinary key queries share the current code root
        // and public existence predicate with key execution.
        if key?.canonicalPath == path.full {
            switch key?.action {
            case .lockedLoad?, .unknown?:
                try push([controlToken("use_i:nn")])
                return
            default: break
            }
        }
        try push([controlToken("cs_if_exist:cTF")]
            + braceKeyArgument([controlToken("c__keys_code_root_str")] + symbolList(path.full, point)))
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

    private func keyCodeDefinition(path: String, body: [TeXToken], direct: Bool = false) -> [TeXToken] {
        [controlToken(direct ? "__keys_cmd_set_direct:nn" : "__keys_cmd_set:nn")]
            + braceKeyArgument(symbolList(path, point)) + braceKeyArgument(body)
    }

    private func keyValueParameter() -> [TeXToken] {
        [TeXToken(symbol: .character("#", 6), point: point),
         TeXToken(symbol: .character("1", 12), point: point)]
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
        let module = try explicitModule ? spellTokens(argument()) : optionKeyModule()
        let contents = try argument()
        if !declare, try keyCollectionMode() {
            throw fail("Ordinary key-list application nested within returned-key collection is unsupported")
        }
        if afterAssignmentToken != nil {
            // Preserve the established, specific boundaries while refusing
            // code-only lists before their first modeled state mutation.
            var reason = "modeled key lists"
            if let first = splitKeys(contents, on: ",").first(where: { !$0.isEmpty }) {
                let (name, _) = try parseKeyField(first)
                if declare {
                    let property = name.split(separator: ".").last.map(String.init) ?? ""
                    if property == "undefine:" { reason = "key deletion" }
                    else if property.hasPrefix("tl_") || property == "store" { reason = "token-list key declaration" }
                    else if property.hasPrefix("bool_") || property.hasPrefix("legacy_if_") || property == "if" || property == "ifnot" {
                        reason = "boolean key declaration"
                    }
                } else if let key = formatKey(module: module, name: name) {
                    if key.checksSetterHook { reason = "token-list key application" }
                    else if case .tokenList? = key.action { reason = "token-list key application" }
                }
            }
            throw fail("Pending afterassignment is unsupported for " + reason)
        }
        if declare {
            if restoreListContext {
                keyContexts.append(FormatKeyContext(meanings: FormatKeyContext.variables.map { state.definitions[.control($0)] },
                                                    choiceIndex: state.counts[39] ?? 0,
                                                    choiceRestoration: try expandList([controlToken("int_use:N"), controlToken("l_keys_choice_int")], use: .macroReplacement)))
                try push([controlToken("baren@restorekey")])
            }
            // The original parser owns delimiter category handling and invokes
            // the current public helper once for this declaration list.
            try push([controlToken("__baren_keys_define:nn")]
                + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(contents))
        } else if knownOnly {
            try push([controlToken("keys_set_known:nnN")]
                + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(contents)
                + [controlToken("l__keys_tmp_clist")])
        } else {
            try push([controlToken("__baren_keys_set_normal:nn")]
                + braceKeyArgument(symbolList(module, point)) + braceKeyArgument(contents))
        }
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

    // The property picks the setter token at declaration. Its meaning and
    // the value are both evaluated later, when the key is applied.
    private static let tokenListSetters = [
        "store": "tl_set:Nn",
        "tl_set:N": "tl_set:Nn", "tl_set:c": "tl_set:Nn",
        "tl_gset:N": "tl_gset:Nn", "tl_gset:c": "tl_gset:Nn",
        "tl_set_e:N": "tl_set:Ne", "tl_set_e:c": "tl_set:Ne",
        "tl_gset_e:N": "tl_gset:Ne", "tl_gset_e:c": "tl_gset:Ne",
        "tl_set_x:N": "tl_set:Nx", "tl_set_x:c": "tl_set:Nx",
        "tl_gset_x:N": "tl_gset:Nx", "tl_gset_x:c": "tl_gset:Nx"
    ]

    func registerTokenListKey() throws {
        guard let setter = Self.tokenListSetters[try textArg()] else {
            throw fail("Invalid token-list key property")
        }
        let target = try nonspace("token-list key target")
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for token-list key registration")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        // Initialization may call user code, including the previous definition
        // of this key. Install the new action only after that code returns.
        var key = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        key.action = .controlSequence("key code > " + path.full)
        key.canonicalPath = path.full
        key.checksSetterHook = true
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
        let body = [controlToken(setter), target]
            + braceKeyArgument(keyValueParameter())
        try push(keyCodeDefinition(path: path.full, body: body))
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
        let (children, initial) = try initializeChoiceKey(&key, module: "", name: path.full)
        var definitions = initial
        for flag in [true, false] {
            let value = flag != flags.contains("i")
            let setter = "bool_" + (flags.contains("g") ? "g" : "")
                + "set_" + (value ? "true" : "false") + ":N"
            definitions += try setChoiceAction(.code(try keyMacro([controlToken(setter), target])),
                                               module: children, name: flag ? "true" : "false")
        }
        definitions += try setChoiceAction(.invalidBoolean, module: children, name: "unknown")
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
        // The generated implicit value has an ordinary TeX meaning, so the
        // current default lookup and equality setter observe later changes.
        try push(definitions + [controlToken("__baren_keys_boolean_default:")])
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
        key.action = .controlSequence("key code > " + path.full)
        key.checksSetterHook = false
        state.formatKeys[path.storageModule, default: [:]][path.key] = key
        // l3keys applies the required-value rule after the current code
        // constructor returns. Its callback may still execute the old key.
        let required = type == "clist" ? [] : [controlToken("baren@requirekeyvalue")]
        try push(keyCodeDefinition(path: path.full, body: [setter, target] + braceKeyArgument([parameter, index])) + required)
    }

    func requireCurrentKeyValue() throws {
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for typed key requirement")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        state.formatKeys[path.storageModule, default: [:]][path.key, default: FormatKey()].valueRule = "required"
    }

    func finalizeCurrentKeyDefault() throws {
        let requested = try argument(), boolean = try textArg() == "1"
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for key default metadata")
        }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        var key = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        // Read the actual meaning after the current default helper returns.
        // A no-op helper keeps the previous default, even though the original
        // still clears the required-value check for a nonempty request.
        let value = controlToken("key default > " + path.full)
        key.fallback = isDefined(value.symbol) && primitiveName(value) != "relax"
            ? try explVariableValue(value) : nil
        key.hasBooleanDefault = boolean && key.fallback?.map(\.symbol) == requested.map(\.symbol)
        if !requested.isEmpty && key.valueRule == "required" { key.valueRule = "optional" }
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
        // Every property exposes its declaration path before invoking the
        // current constructor, including choices and initial values.
        setTokenMacro("l_keys_path_str", symbolList(path.full, point))
        setTokenMacro("l_keys_path_tl", symbolList(path.full, point))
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
                + braceKeyArgument([controlToken("c__keys_code_root_str")] + symbolList(path.full, point))
                + [controlToken("__keys_cs_undefine:c")]
                + braceKeyArgument([controlToken("c__keys_default_root_str")] + symbolList(path.full, point)))
            return
        case "code:n", "code":
            key.action = .controlSequence("key code > " + path.full)
            key.checksSetterHook = false
            afterDefinition = [controlToken("__keys_cmd_set:nn")]
                + braceKeyArgument(symbolList(path.full, point)) + braceKeyArgument(value)
        case "cs_set:Np", "cs_set:cp", "cs_set_protected:Np", "cs_set_protected:cp",
             "cs_gset:Np", "cs_gset:cp", "cs_gset_protected:Np", "cs_gset_protected:cp":
            key.action = .controlSequence("key code > " + path.full)
            key.checksSetterHook = false
            let helper = property.hasSuffix(":cp") ? "__keys_cs_set:Ncpn" : "__keys_cs_set:NNpn"
            let setter = String(property.prefix { $0 != ":" }) + ":Npn"
            // The original helper scans the target and parameter text and
            // creates an ordinary protected key action. Keep that stream
            // intact so current helpers, target categories and extra tokens
            // have their ordinary TeX effects at declaration and assignment.
            afterDefinition = [controlToken(helper), controlToken(setter)] + value + braceKeyArgument([])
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
            let (children, initial) = try initializeChoiceKey(&key, module: module, name: name)
            afterDefinition = initial
            let inverse = property == "ifnot" || property.contains("_inverse")
            for flag in [true, false] {
                let setter = "legacy_if_" + (property.contains("_gset") ? "g" : "")
                    + "set_" + (flag != inverse ? "true" : "false") + ":n"
                afterDefinition += try setChoiceAction(.code(try keyMacro([controlToken(setter)] + braceKeyArgument(value))),
                                                       module: children, name: flag ? "true" : "false")
            }
            afterDefinition += try setChoiceAction(.invalidBoolean, module: children, name: "unknown")
            let targetName = symbolList("if", point) + value
            // Legacy keys install their child code and default before newif.
            afterDefinition += [controlToken("__baren_keys_default_set:n")]
                + braceKeyArgument(symbolList("true", point))
                + [controlToken("cs_if_exist:cF")] + braceKeyArgument(targetName)
                + braceKeyArgument([controlToken("exp_args:Nc"), controlToken("newif")] + braceKeyArgument(targetName))
        case let property where Self.tokenListSetters[property] != nil:
            guard afterAssignmentToken == nil else {
                throw fail("Pending afterassignment is unsupported for token-list key declaration")
            }
            if !keyContexts.isEmpty {
                keyContexts[keyContexts.count - 1].rejectPendingAssignmentHook = true
            }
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
                braceKeyArgument(symbolList(property, point)) + [target]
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
            let (_, definitions) = try initializeChoiceKey(&key, module: module, name: name)
            afterDefinition = definitions
        case "choices:nn":
            let (choices, code) = try scanArgument(value) { (try argument(), try argument()) }
            let (_, definitions) = try initializeChoiceKey(&key, module: module, name: name)
            // Original token execution preserves the current clist mapper,
            // increment function, and constructor-visible choice number.
            afterDefinition = definitions + [controlToken("__baren_keys_choices_make:nn")]
                + braceKeyArgument(choices) + braceKeyArgument(code)
        case "meta:n", "meta:nn":
            key.action = .controlSequence("key code > " + path.full)
            key.checksSetterHook = false
            // Keep the original property argument stream intact: surplus
            // tokens execute after the two arguments, rather than disappearing
            // inside a host-language tuple parser.
            afterDefinition = [controlToken("__keys_meta_make:" + (property == "meta:n" ? "n" : "nn"))]
                + (property == "meta:n" ? braceKeyArgument(value) : value)
        case "initial:n":
            // Its code executes before the next declaration, which can redefine this very key.
            try push([controlToken("__keys_initialise:n")] + braceKeyArgument(value))
            return
        case "default:n", "default":
            afterDefinition = [controlToken("__baren_keys_default_set:n")] + braceKeyArgument(value)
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

    private func initializeChoiceKey(_ key: inout FormatKey, module: String, name: String) throws -> (String, [TeXToken]) {
        let path = keyPath(module: module, name: name)
        let parent = keyPath(module: "", name: path.module)
        guard state.formatKeys[parent.storageModule]?[parent.key]?.isChoice != true else {
            throw fail("Nested choice key: " + name)
        }
        key.action = .controlSequence("key code > " + path.full)
        key.checksSetterHook = false
        key.isChoice = true
        let definitions = keyCodeDefinition(path: path.full,
            body: [controlToken("__keys_choice_find:n")] + braceKeyArgument(keyValueParameter()), direct: true)
            + (try setChoiceAction(.invalidChoice, module: path.full, name: "unknown"))
        return (path.full, definitions)
    }

    private func setChoiceAction(_ action: FormatKey.Action, module: String, name: String) throws -> [TeXToken] {
        let path = keyPath(module: module, name: name)
        var child = state.formatKeys[path.storageModule]?[path.key] ?? FormatKey()
        child.action = .controlSequence("key code > " + path.full)
        child.canonicalPath = path.full
        child.checksSetterHook = false
        state.formatKeys[path.storageModule, default: [:]][path.key] = child
        let body: [TeXToken]
        let direct: Bool
        switch action {
        case .code(let code):
            body = try code.body.tokens(in: self)
            direct = false
        case .indexedChoice(let choice, let index, let code):
            body = [controlToken("tl_set:Nn"), controlToken("l_keys_choice_tl")] + braceKeyArgument(choice)
                + [controlToken("int_set:Nn"), controlToken("l_keys_choice_int")]
                + braceKeyArgument(symbolList(String(index), point))
                + (try replacingParameters(in: code.body.tokens(in: self), arguments: [choice]))
            direct = false
        case .invalidBoolean:
            body = [controlToken("msg_error:nne")]
                + braceKeyArgument(symbolList("keys", point))
                + braceKeyArgument(symbolList("boolean-values-only", point))
                + braceKeyArgument([controlToken("l_keys_path_str")])
            direct = true
        case .invalidChoice:
            body = [controlToken("msg_error:nnee")]
                + braceKeyArgument(symbolList("keys", point))
                + braceKeyArgument(symbolList("choice-unknown", point))
                + braceKeyArgument([controlToken("l_keys_path_str")])
                + braceKeyArgument(keyValueParameter())
            direct = true
        default: throw fail("Unsupported generated choice action")
        }
        return keyCodeDefinition(path: path.full, body: body, direct: direct)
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
        let selected = formatKey(module: module, name: name)
        let known = selected?.action != nil
        if knownOnly && !known { return }
        let key = known ? selected : formatKey(module: path.module, name: "unknown")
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
        // Compatibility entry for previously saved native meta-key bodies.
        // Re-entry always inherits the outer parser mode and relative path.
        let module = try argument(), values = try argument()
        try push([controlToken("__keys_set:nn")] + braceKeyArgument(module) + braceKeyArgument(values))
    }

    func prepareKnownKeyDefault() throws {
        guard try keyCollectionMode() else { return }
        let path = keyPath(module: "", name: try textValue([controlToken("l_keys_path_str")]))
        let key = state.formatKeys[path.storageModule]?[path.key]
        if key?.hasBooleanDefault != true && (key?.fallback != nil || isDefined(.control("key default > " + path.full))) {
            throw fail("Default-valued keys are unsupported by returned-key collection")
        }
    }

    func executePreparedKnownKey() throws {
        // The original dispatch asks the current public existence predicate.
        // A replaced predicate may select the unknown arm even for an actual
        // code meaning; the host registry must not override that decision.
        try push([controlToken("__baren_keys_execute:")])
    }

    func executePreparedPresentKey() throws {
        let fullPath = try textValue([controlToken("l_keys_path_str")])
        let path = keyPath(module: "", name: fullPath)
        let key = state.formatKeys[path.storageModule]?[path.key]
        let action = key?.action ?? .controlSequence("key code > " + fullPath)
        guard key?.usage != "preamble" || !document else { throw fail("Key used outside its allowed phase: " + path.key) }
        if let rule = key?.valueRule, rule != "optional" {
            let noValue = try scanArgument([controlToken("l__keys_no_value_bool")]) { try integer() } != 0
            guard (!noValue || rule != "required") && (noValue || rule != "forbidden") else {
                throw fail("Invalid value for key: " + path.key)
            }
        }
        if case .controlSequence = action {
            let hook = try key?.checksSetterHook == true && !keyCollectionMode()
                ? [controlToken("baren@checkkeyhook")] : []
            // Match the original unbraced path/value arguments. Their current
            // meanings, the code root, and the execution helper remain live.
            try push([controlToken("__keys_execute:no"), controlToken("l_keys_path_str"),
                      controlToken("l_keys_value_tl")] + hook)
            return
        }
        let value = try explVariableValue(controlToken("l_keys_value_tl"))
        try runFormatKeyAction(action, module: path.module, name: path.key, fullPath: path.full,
                               keyString: symbolList(path.key, point), value: value, hasContext: false)
    }

    func executePreparedUnknownKey() throws {
        // Keep the original path expression unevaluated until the current
        // execution helper receives it; an empty module retains its slash.
        try push([controlToken("__keys_execute:no")]
            + braceKeyArgument([controlToken("l__keys_module_str")] + symbolList("/unknown", point))
            + [controlToken("l_keys_value_tl")])
    }

    func executeLegacyUnknownKey() throws {
        let fullPath = try textValue([controlToken("l_keys_path_str")])
        let path = keyPath(module: "", name: fullPath)
        let handlerPath = keyPath(module: path.module, name: "unknown")
        // DeclareUnknownKeyHandler retains the kernel's two-argument native
        // adapter. Ordinary l3keys unknown code follows the predicate above.
        if let action = state.formatKeys[handlerPath.storageModule]?[handlerPath.key]?.action,
           case .unknown = action {
            let value = try explVariableValue(controlToken("l_keys_value_tl"))
            try runFormatKeyAction(action, module: path.module, name: path.key, fullPath: fullPath,
                                   keyString: symbolList(path.key, point), value: value, hasContext: false)
        } else {
            try push([controlToken("msg_error:nnee")]
                + braceKeyArgument(symbolList("keys", point))
                + braceKeyArgument(symbolList("unknown", point))
                + braceKeyArgument([controlToken("l_keys_path_str")])
                + braceKeyArgument([controlToken("l__keys_module_str")]))
        }
    }

    func checkKeyAssignmentHook() throws {
        guard afterAssignmentToken == nil else {
            throw fail("Pending afterassignment is unsupported for token-list key context restoration")
        }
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
            let guardHook = try keyCollectionMode() ? [] : [controlToken("baren@checkkeyhook")]
            try push([controlToken(global ? "tl_gset:Nn" : "tl_set:Nn"), target] + braceKeyArgument(value) + guardHook)
        case .invalidBoolean:
            throw fail("Invalid boolean key value: " + (try textValue(value)))
        case .invalidChoice:
            throw fail("Unsupported choice for " + name + ": " + (try textValue(value)))
        case .indexedChoice(let choice, let index, let code):
            let setup = [controlToken("tl_set:Nn"), controlToken("l_keys_choice_tl")] + braceKeyArgument(choice)
                + [controlToken("int_set:Nn"), controlToken("l_keys_choice_int")] + braceKeyArgument(symbolList(String(index), point))
            try push(setup + replacingParameters(in: code.body.tokens(in: self), arguments: [choice]))
        case .controlSequence(let name):
            let codePath = keyPath(module: "", name: String(name.dropFirst("key code > ".count)))
            let guarded = state.formatKeys[codePath.storageModule]?[codePath.key]?.checksSetterHook == true
            let hook = try guarded && !keyCollectionMode() ? [controlToken("baren@checkkeyhook")] : []
            try push([controlToken(name)] + braceKeyArgument(value) + hook)
        case .code(let code):
            try push(braceKeyArgument(value)); try macroCall(code)
        }
    }
}
