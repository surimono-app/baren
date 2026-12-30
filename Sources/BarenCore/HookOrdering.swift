/// A hook-specific rule for a pair takes precedence over the default for that
/// pair. LaTeX sorts the contributors, retaining statement order within each.
private struct HookLabelPair: Hashable {
    let first: HookLabel
    let second: HookLabel
    init(_ a: HookLabel, _ b: HookLabel) {
        // A rule and its reverse share a key even when Swift compares the
        // two spellings as equal. Direction lives in the rule itself.
        let inOrder = a.text == b.text
            ? a.text.utf8.lexicographicallyPrecedes(b.text.utf8) : a.text < b.text
        (first, second) = inOrder ? (a, b) : (b, a)
    }
}

private enum HookOrderRule {
    case before(HookLabel, HookLabel)
    case voids(HookLabel)
    case incompatible(error: Bool)
}

private struct CachedHookOrder {
    let names: [HookLabel]
    let reversed: Bool
    let labels: [HookLabel]
}

/// One job owns the rules and the order compiled from them. Running
/// headers inherit the rules, but perform their own first-use diagnostics.
struct HookOrdering {
    static let defaultHook = "??"

    var controlNames: TeXControlNames = .ordinary
    private var rules: [TeXSymbol: [HookLabelPair: HookOrderRule]] = [:]
    private var cache: [TeXSymbol: CachedHookOrder] = [:]

    var uncached: HookOrdering { HookOrdering(controlNames: controlNames, rules: rules) }

    func hasLocalRules(for hook: String) -> Bool { rules[controlNames.symbol(hook)]?.isEmpty == false }
    var hasDefaultRules: Bool { hasLocalRules(for: Self.defaultHook) }

    func hasApplicableRules(for hook: String, labels: [HookLabel]) -> Bool {
        let labels = Set(labels)
        func applies(_ pair: HookLabelPair) -> Bool {
            pair.first != pair.second && labels.contains(pair.first) && labels.contains(pair.second)
        }
        return rules[controlNames.symbol(hook)]?.keys.contains(where: applies) == true ||
            rules[.control(Self.defaultHook)]?.keys.contains(where: applies) == true
    }

    mutating func invalidate(_ hook: String) {
        cache.removeValue(forKey: controlNames.symbol(hook))
    }

    fileprivate mutating func set(_ rule: HookOrderRule?, for hook: String, between lhs: HookLabel, and rhs: HookLabel) {
        rules[controlNames.symbol(hook), default: [:]][HookLabelPair(lhs, rhs)] = rule
        if hook == Self.defaultHook { cache.removeAll() }
        else { invalidate(hook) }
    }

    // Diagnostic callbacks must not re-enter this table during a sort.
    mutating func labels(_ names: [HookLabel], for hook: String, reversed: Bool,
                         warning: (String) throws -> Void, fail: (String) -> EngineDiagnostic) throws -> [HookLabel] {
        let key = controlNames.symbol(hook)
        if let cached = cache[key], cached.names == names, cached.reversed == reversed {
            return cached.labels
        }
        func remember(_ labels: [HookLabel]) -> [HookLabel] {
            cache[key] = CachedHookOrder(names: names, reversed: reversed, labels: labels)
            return labels
        }
        var rules = self.rules[.control(Self.defaultHook)] ?? [:]
        let localRules = self.rules[key] ?? [:]
        rules.merge(localRules) { _, local in local }
        guard !rules.isEmpty else { return remember(reversed ? Array(names.reversed()) : names) }
        let ranks = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, $0.offset) })
        var remaining = Array(repeating: 0, count: names.count)
        var outgoing = Array(repeating: [Int](), count: names.count)
        var hidden = Set<HookLabel>()
        // The kernel visits label pairs in registration order. This also
        // determines the FIFO order when several successors become available.
        let pairs = rules.compactMap { pair, rule -> (Int, Int, HookOrderRule, Bool)? in
            guard let a = ranks[pair.first], let b = ranks[pair.second], a != b else { return nil }
            return (max(a, b), min(a, b), rule, reversed && localRules[pair] != nil)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        for (a, b, rule, reverseEdge) in pairs {
            switch rule {
            case .before(let first, _):
                let lhs = names[a] == first ? a : b
                let rhs = lhs == a ? b : a
                // LaTeX applies a default rule in the default rule table's
                // forward direction, even when this hook reverses its labels.
                let (from, to) = reverseEdge ? (rhs, lhs) : (lhs, rhs)
                outgoing[from].append(to)
                remaining[to] += 1
            case .voids(let label):
                hidden.insert(label)
            case .incompatible(let isError):
                let message = "Incompatible LaTeX hook labels in " + hook + ": " + names[b].text + ", " + names[a].text
                if isError { throw fail(message) }
                try warning(message)
            }
        }
        var queue = names.indices.filter { remaining[$0] == 0 }
        var front = 0
        while front < queue.count {
            for successor in outgoing[queue[front]] {
                remaining[successor] -= 1
                if remaining[successor] == 0 { queue.append(successor) }
            }
            front += 1
        }
        guard queue.count == names.count else { throw fail("Cyclic LaTeX hook rules for " + hook) }
        let result = queue.map { names[$0] }.filter { !hidden.contains($0) }
        return remember(reversed ? Array(result.reversed()) : result)
    }
}

extension EngineJob {
    func setHookRule(command: String) throws {
        let hooks = command == "DeclareDefaultHookRule" ? HookOrdering.defaultHook : try hookNameArgument()
        let lhs = try hookRuleLabel()
        let relation = command == "ClearHookRule" ? "unrelated" : try textArg()
        let rhs = try hookRuleLabel()
        if hooks == HookOrdering.defaultHook, document { throw fail("Default hook rules belong in the preamble") }
        if hookRegistry.isCompleted(hooks) {
            throw fail("Hook rule declared after the one-time hook ran: " + hooks)
        }
        let rule: HookOrderRule?
        switch relation {
        case "before", "<": rule = .before(lhs, rhs)
        case "after", ">": rule = .before(rhs, lhs)
        case "voids": rule = .voids(rhs)
        case "incompatible-warning": rule = .incompatible(error: false)
        case "incompatible-error": rule = .incompatible(error: true)
        case "unrelated": rule = nil
        default: throw fail("Unknown LaTeX hook rule: " + relation)
        }
        hookRegistry.ordering.set(rule, for: hooks, between: lhs, and: rhs)
    }

    private func hookRuleLabel() throws -> HookLabel {
        let label = try hookNameArgument()
        return HookLabel(label == "." ? loader.hookLabel ?? "top-level" : label, using: controlNames)
    }

    func orderedLabels(_ names: [HookLabel], for hook: String, reversed: Bool) throws -> [HookLabel] {
        try hookRegistry.ordering.labels(names, for: hook, reversed: reversed,
                                warning: { try recordTranscript($0) }, fail: { fail($0) })
    }
}
