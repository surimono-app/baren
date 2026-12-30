// LaTeX environments have an ordinary opening macro and a separate end macro.
// The closing tokens run in the environment group, before local definitions
// and assignments are restored.
extension EngineJob {
    func defineEnvironment(renew: Bool) throws {
        let short = try takeStar()
        let name = try textArg()
        let target = generatedControl(name)
        try checkDefinableName(target)
        let exists = !availableForDefinition(target)
        guard renew == exists else {
            throw fail(renew ? "Undefined environment: " + name : "Environment already defined: " + name)
        }
        let opening = try commandBody(isLong: !short)
        let closing = try argument()
        try validateBody(closing, parameters: 0)
        assign(target, .macro(opening), global: false)
        assign(generatedControl("end" + name), .macro(TeXMacro(prefix: [], delimiters: [], body: closing,
                                                      optionalFirst: nil, isLong: !short)), global: false)
    }

    func beginEnvironment(_ name: String, nameTokens: [TeXToken]) throws {
        let before = "env/" + name + "/before"
        if hookRegistry[before] != nil {
            try push([controlToken("baren@openenv")] + braceKeyArgument(nameTokens))
            try useNamedHook(before)
        } else {
            try openEnvironment(name, nameTokens: nameTokens)
        }
    }

    func openEnvironment(_ name: String, nameTokens: [TeXToken]) throws {
        let token = controlToken(name)
        guard isDefined(token.symbol) else { throw fail("Unknown environment: " + name) }
        guard saved.count < 512 else { throw fail("Group nesting limit exceeded") }
        beginGroup(.semiSimple, semi: true)
        environmentStack.append((name, saved.count, rebuilt: false))
        setTokenMacro("@currenvir", nameTokens)
        try push([token])
        try useNamedHook("env/" + name + "/begin")
    }

    // A collector can discard the opening group, then build a new one
    // around its own end (also in the preamble). An inherited @currenvir
    // inside an unclosed inner group is not such a replacement.
    var hasLocalEnvironmentGroup: Bool {
        guard let group = groups.last, group.kind == .semiSimple, group.localEnvironmentName,
              saved.count > (environmentStack.last?.depth ?? 0),
              case .macro(let current)? = state.definitions[.control("@currenvir")] else { return false }
        return current.prefix.isEmpty && current.delimiters.isEmpty && current.optionalFirst == nil
            && current.documentArguments == nil
    }

    // lrbox closes its initial environment group before opening the hbox.
    // Register its replacement before the nested color group hides it
    // from endEnvironment. The normal name and depth checks still apply.
    func registerBoxEnvironment() throws {
        guard hasLocalEnvironmentGroup, groups.dropLast().last?.kind == .hbox,
              case .macro(let current)? = state.definitions[.control("@currenvir")] else {
            throw fail("Expected a local environment group inside the stored box")
        }
        let name = try textValue(current.body.tokens(in: self))
        environmentStack.append((name, saved.count, rebuilt: false))
    }

    func endEnvironment(_ name: String, nameTokens: [TeXToken]) throws {
        if hasLocalEnvironmentGroup {
            let key = TeXSymbol.control("@currenvir")
            let requested = TeXMacro(prefix: [], delimiters: [], body: nameTokens, optionalFirst: nil)
            if sameMeaning(state.definitions[key], .macro(requested), leftSymbol: key, rightSymbol: key) {
                environmentStack.append((name, saved.count, rebuilt: true))
            }
        }
        // The closing macro may itself end an inner environment, as in a
        // user-defined wrapper around quote. Check the name after it runs.
        let endHook = "env/" + name + "/end"
        var actions = hookRegistry[endHook] == nil ? [] : hookInvocation(endHook)
        let closing = controlToken("end" + name)
        if isDefined(closing.symbol) { actions.append(closing) }
        actions.append(controlToken("@checkend"))
        actions += braceKeyArgument(nameTokens)
        actions.append(controlToken("baren@endenv"))
        try push(actions)
    }

    func restoreEnvironment() throws {
        guard let active = environmentStack.last else { throw fail("Unclosed group at end of environment") }
        if saved.count != active.depth {
            // A collector can return the opening group immediately, install
            // @currenvir in the caller and supply the matching begingroup
            // only in its end macro. Close that one group, never the caller.
            guard active.rebuilt, saved.count == active.depth + 1,
                  let tail = groups.last, tail.kind == .semiSimple, !tail.localEnvironmentName,
                  groups.dropLast().last?.localEnvironmentName == true else {
                throw fail("Unclosed group at end of environment")
            }
            environmentStack[environmentStack.count - 1].depth = saved.count
        }
        let after = "env/" + active.name + "/after"
        // The tokens released by \endgroup precede \UseHook. In lrbox
        // they include the closing brace that installs the finished box.
        // Look up the hook and the space flag only after they have run.
        if afterGroupTokens[saved.count]?.isEmpty == false {
            try push(hookInvocation(after) + [controlToken("baren@envignore")])
            try endGroup(semi: true)
            return
        }
        try endGroup(semi: true)
        if hookRegistry[after] != nil {
            try push([controlToken("baren@envignore")])
            try useNamedHook(after)
        } else {
            try ignoreSpacesAfterEnvironment()
        }
    }

    func ignoreSpacesAfterEnvironment() throws {
        if sameMeaning(controlToken("if@ignore"), controlToken("iftrue")) {
            try push([controlToken("@ignorefalse"), controlToken("ignorespaces")])
        }
    }
}
