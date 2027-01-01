// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

extension EngineJob {
    // lthooks compiles registered hook bodies through the current exp_not:V.
    // Baren's direct hook storage cannot reproduce a replaced compiler helper.
    func checkHookCompilationValueProtection() throws {
        guard try hasKernelMeaning(controlToken("exp_not:V"), named: "exp_not:V") else {
            throw fail("Hook initialization with a redefined \\exp_not:V is unsupported")
        }
    }

    func normalizedHookName(_ name: String) -> String {
        var value = name[...]
        while value.first == " " { value.removeFirst() }
        while value.last == " " { value.removeLast() }
        if value == "." { return loader.hookLabel ?? "top-level" }
        if value.hasPrefix("./") { return (loader.hookLabel ?? "top-level") + "/" + value.dropFirst(2) }
        return String(value)
    }

    func hookNameArgument(normalized: Bool = true) throws -> String {
        try hookNameText(argument(), normalized: normalized)
    }

    func hookNameText(_ tokens: [TeXToken], normalized: Bool = true) throws -> String {
        var name = ""
        for token in try expandList(tokens) {
            guard let literal = token.symbol.literal else { throw fail("Invalid token in hook name: " + token.symbol.notation) }
            name += literal
        }
        let value = normalized ? normalizedHookName(name) : name
        guard !normalized || !value.isEmpty else { throw fail("Hook name cannot be empty") }
        return value
    }

    func addToNamedHook(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let requested = try option().map { try hookNameText($0) }
        let label: String?
        if let requested { label = requested == "top-level" ? nil : requested }
        else { label = loader.hookLabel }
        let code = try argument()
        try addHookCode(hook, label: label, code: code, usesArguments: usesArguments)
    }

    func addExplHookCode(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let label = try hookNameArgument()
        let code = try argument()
        try addHookCode(hook, label: label == "top-level" ? nil : label,
                        code: code, usesArguments: usesArguments)
    }

    private func addHookCode(_ hook: String, label: String?, code: [TeXToken], usesArguments: Bool) throws {
        guard label != nil || loader.hookLabel == nil else {
            throw fail("LaTeX Error: A class or package cannot use the top-level hook label")
        }
        if usesArguments {
            if let count = hookRegistry[hook]?.argumentCount {
                guard count > 0 else { throw fail("LaTeX Error: Hook '" + hook + "' has no arguments") }
                try validateBody(code, parameters: count)
            }
            guard hookRegistry[hook]?.phase != .completed else {
                throw fail("LaTeX Error: Hook '" + hook + "' cannot supply arguments")
            }
        }
        // Before document initialization the original defers compilation, so
        // a temporary preamble redefinition may still be restored safely.
        if documentInitializationStarted && hook == "shipout/firstpage" {
            try checkHookCompilationValueProtection()
        }
        try registerHookCode(hook, label: label, tokens: code, usesArguments: usesArguments)
    }

    private func registerHookCode(_ hook: String, label: String?, tokens: [TeXToken], usesArguments: Bool) throws {
        switch hookRegistry.register(hook, tokens: tokens, label: label, usesArguments: usesArguments) {
        case .stored:
            if document && !beginningDocument && hook == "cmd/item/before" {
                try installItemBeforeHook()
            }
        case .runNow: try push(tokens)
        case .cannotSupplyArguments: throw fail("LaTeX Error: Hook '" + hook + "' cannot supply arguments")
        }
    }

    func removeHookCode(expl: Bool) throws {
        let hook = try hookNameArgument()
        let label: String
        if expl { label = try hookNameArgument() }
        else { label = try option().map { try hookNameText($0) } ?? loader.hookLabel ?? "top-level" }
        if !hookRegistry.remove(hook, label: label) {
            try recordTranscript("LaTeX hooks Warning: Cannot remove label '" + label + "' from hook '" + hook + "'")
        }
    }

    func addToNextNamedHook(usesArguments: Bool) throws {
        let hook = try hookNameArgument()
        let code = try argument()
        if usesArguments, DocumentHookKind(rawValue: hook) != nil {
            throw fail("LaTeX Error: Hook '" + hook + "' has no arguments")
        }
        if usesArguments, let count = hookRegistry[hook]?.argumentCount {
            guard count > 0 else { throw fail("LaTeX Error: Hook '" + hook + "' has no arguments") }
            try validateBody(code, parameters: count)
        }
        hookRegistry.addNext(hook, tokens: code, usesArguments: usesArguments)
        if document && !beginningDocument && hook == "cmd/item/before" {
            try installItemBeforeHook()
        }
    }

    // LaTeX defers preamble command patches until the packages have
    // finished replacing commands. Patch the current meaning exactly
    // once; an earlier saved copy (e.g. hyperref's H@item) stays intact.
    func installItemBeforeHook() throws {
        let hook = "cmd/item/before"
        guard let pending = hookRegistry[hook], pending.declaredReversed == nil,
              pending.phase != .completed, pending.hasContributions || !pending.nextContributions.isEmpty else { return }
        let item = controlToken("item")
        guard state.globalDefinitions == 0, case .macro(var definition)? = getMeaning(item),
              definition.prefix.isEmpty, definition.delimiters.isEmpty, definition.optionalFirst == nil,
              definition.documentArguments == nil, !definition.isOuter else {
            throw fail("The cmd/item/before hook requires an ordinary parameterless item command")
        }
        let contributions = pending.contributions(labels: pending.names, reversed: false) + pending.nextContributions
        guard !contributions.contains(where: { $0.usesArguments }) else {
            throw fail("LaTeX Error: Hook 'cmd/item/before' has no arguments")
        }
        let invocation = [controlToken("UseHookWithArguments")] + braceKeyArgument(symbolList(hook, point))
            + braceKeyArgument(symbolList("0", point))
        try definition.editBody(in: self) { $0.insert(contentsOf: invocation, at: 0) }
        try definition.validateDefinition(in: self)
        assign(item.symbol, .macro(definition), global: true)
        hookRegistry.declare(hook, reversed: false, argumentCount: 0)
    }

    func clearNextNamedHook() throws {
        let hook = try hookNameArgument()
        hookRegistry.clearNext(hook)
    }

    private func nextHookInvocation(_ hook: String, arguments: [[TeXToken]]) -> [TeXToken] {
        [controlToken("baren@usenexthook")] + braceKeyArgument(symbolList(hook, point))
            + braceKeyArgument(symbolList(String(arguments.count), point)) + arguments.flatMap(braceKeyArgument)
    }

    func useNextNamedHook() throws {
        let hook = try textArg()
        let count = try hookArgumentCount(argument())
        let arguments = try (0..<count).map { _ in try argument() }
        guard let registered = hookRegistry[hook] else { return }
        // Merely storing next code does not declare an arbitrary hook. It
        // remains available when NewHook later makes that hook usable.
        guard hookRegistry.reversedOrder(for: hook) != nil else { return }
        if isPackingRunningHead && !registered.nextContributions.isEmpty {
            throw fail("An effectful hook inside a running head is unsupported: " + hook)
        }
        if !registered.nextContributions.isEmpty && state.globalDefinitions != 0 {
            throw fail("Nonzero globaldefs is unsupported while consuming next-use hook code")
        }
        hookRegistry.clearNext(hook)
        var tokens: [TeXToken] = []
        for contribution in registered.nextContributions {
            let code = contribution.usesArguments
                ? try replacingParameters(in: contribution.tokens, arguments: arguments) : contribution.tokens
            guard tokens.count + code.count <= 250_000 else { throw fail("Next hook invocation is too large") }
            tokens += code
        }
        try push(tokens)
    }

    func hookArgumentCount(_ tokens: [TeXToken]) throws -> Int {
        let count = try scanArgument(tokens) { try integerExpression(deferBranchAt: nil) }
        guard (0...9).contains(count) else { throw fail("A hook accepts between zero and nine arguments") }
        return count
    }

    func declareNamedHook(reversed: Bool, withArguments: Bool) throws {
        let hook = try hookNameArgument()
        let count = withArguments ? try hookArgumentCount(argument()) : 0
        guard hookRegistry[hook]?.declaredReversed == nil, !hookRegistry.isCompleted(hook) else {
            throw fail("LaTeX Error: Hook '" + hook + "' has already been declared")
        }
        let pending = hookRegistry[hook] ?? DocumentHook()
        for entry in pending.contributions(labels: pending.names, reversed: false) + pending.nextContributions where entry.usesArguments {
            try validateBody(entry.tokens, parameters: count)
        }
        hookRegistry.declare(hook, reversed: reversed, argumentCount: count)
    }

    private func registeredContributions(_ hook: String) throws -> [DocumentHook.Contribution] {
        guard let registered = hookRegistry[hook],
              let reversed = hookRegistry.reversedOrder(for: hook) else { return [] }
        let labels = try orderedLabels(registered.names, for: hook, reversed: reversed)
        return registered.contributions(labels: labels, reversed: reversed)
    }

    func hookInvocation(_ name: String, once: Bool = false) -> [TeXToken] {
        [controlToken(once ? "UseOneTimeHook" : "UseHook")] + braceKeyArgument(symbolList(name, point))
    }

    func useNamedHookOnce(_ hook: String) throws { try useNamedHook(hook, once: true) }

    func useNamedHook(_ hook: String, fallbackCount: [TeXToken]? = nil, once: Bool = false,
                      compilation: DocumentHook.Compilation = .automatic) throws {
        if compilation == .automatic, hook == "file/after", !once, fallbackCount == nil,
           !documentInitializationStarted, afterAssignmentToken != nil {
            // The generic hook is declared even when empty. Replay the
            // observable preamble assignments before resolving its code.
            // Without labels the kernel compiles a reference to live top-level
            // and next code. Otherwise it copies labels *after* the first let.
            let labelled = !(hookRegistry[hook]?.names.isEmpty ?? true)
            let setup = labelled ? [controlToken("baren@reversefilehook")] : []
            let run = controlToken(labelled ? "baren@runfileafter" : "baren@runtoplevelfileafter")
            try push([controlToken("baren@compilefileafter")] + braceKeyArgument(setup) + [run])
            return
        }
        let kind = DocumentHookKind(rawValue: hook)
        if once {
            if hookRegistry.isCompleted(hook) { return }
            if let kind, hookRegistry.documentHook(kind)?.phase == .running { return }
        }
        // A declared hook itself reads its arguments. LaTeX uses the count
        // supplied at the call site to discard arguments for a missing hook.
        let count = try hookRegistry[hook]?.argumentCount ?? fallbackCount.map(hookArgumentCount) ?? 0
        let arguments = try (0..<count).map { _ in try argument() }
        var tokens: [TeXToken] = []
        if let kind {
            if let registered = hookRegistry.documentHook(kind), registered.phase == .pending { tokens = try orderedDocumentTokens(registered, name: hook) }
        } else if fallbackCount == nil || hookRegistry[hook]?.argumentCount != nil {
            let contributions = compilation == .topLevelOnly
                ? hookRegistry[hook]?.contributions(labels: [], reversed: true) ?? []
                : try registeredContributions(hook)
            for contribution in contributions {
                let code = contribution.usesArguments
                    ? try replacingParameters(in: contribution.tokens, arguments: arguments) : contribution.tokens
                guard tokens.count + code.count <= 250_000 else { throw fail("Hook invocation is too large") }
                tokens += code
            }
        }
        if isPackingRunningHead && (once || !tokens.isEmpty) {
            throw fail("An effectful hook inside a running head is unsupported: " + hook)
        }
        if once { hookRegistry.completeOnce(hook) }
        // Resolve the next-code queue after permanent code has run. Permanent
        // contributions may add or clear it for this very invocation.
        tokens += nextHookInvocation(hook, arguments: arguments)
        try push(tokens)
    }

    func registerDocumentHook(_ kind: DocumentHookKind) throws {
        if kind == .begin && document && hookRegistry.documentHook(kind)?.phase == .completed {
            throw fail("AtBeginDocument can be used only in the preamble")
        }
        let tokens = try argument()
        try registerHookCode(kind.rawValue, label: loader.hookLabel, tokens: tokens, usesArguments: false)
    }

    private func orderedDocumentTokens(_ registered: DocumentHook, name: String) throws -> [TeXToken] {
        let labels = try orderedLabels(registered.names, for: name, reversed: false)
        return registered.contributions(labels: labels, reversed: false).flatMap(\.tokens)
    }

    func startDocumentHook(_ kind: DocumentHookKind) throws {
        let registered = hookRegistry.documentHook(kind) ?? DocumentHook()
        guard registered.phase != .running else { throw fail("Recursive document hook") }
        // The document still needs its lifecycle continuations after an
        // earlier explicit one-time call. Do not execute its code twice.
        var tokens: [TeXToken] = []
        if registered.phase == .pending {
            tokens = try orderedDocumentTokens(registered, name: kind.rawValue)
            tokens += nextHookInvocation(kind.rawValue, arguments: [])
        }
        hookRegistry.start(kind)
        if kind == .end && (!tokens.isEmpty || hasPendingRunIn) {
            // LaTeX runs its end hook before the clearpage that finishes any
            // run-in title still waiting for its first body paragraph.
            tokens += [controlToken("if@noskipsec"), controlToken("leavevmode"),
                       controlToken("global"), controlToken("@noskipsecfalse"), controlToken("fi")]
        }
        if kind == .end {
            // A class can scan past the hook with a delimited argument and
            // replay the check, page flush and auxiliary group separately.
            // TeX scans those delimiters without expanding a continuation.
            let name = "document".unicodeScalars.map { TeXToken(symbol: .character($0, 11), point: point) }
            tokens.append(controlToken("@kernel@after@enddocument"))
            tokens.append(controlToken("@checkend"))
            tokens += braceKeyArgument(name)
            tokens += ["clearpage", "baren@afterlastpage", "begingroup", "baren@afteraux",
                       "baren@endinfo", "endgroup", "baren@afterend"].map(controlToken)
        }
        if tokens.isEmpty {
            guard canPushInputFrame() else { throw fail("Document hook nesting limit exceeded") }
            frames.append(TeXFrame([]))
        } else {
            // Complete the hook before returning to the calling field.
            try push(tokens, separateReturn: true)
            frames.last?.endsOptionBody = true
        }
        frames.last?.completesDocumentHook = kind
    }

    func finishDocumentHook(_ kind: DocumentHookKind) throws {
        if kind == .end { try finishCustomOutput(at: point) }
        hookRegistry.finish(kind)
        if kind == .begin {
            for symbol in preambleOnly { assign(symbol, .alias(.control("baren@notpreamble")), global: true) }
            preambleOnly.removeAll()
        } else {
            document = false
            done = true
        }
    }
}
