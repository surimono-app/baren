/// A hook-specific rule for a pair takes precedence over the default for that
/// pair. LaTeX sorts the contributors, retaining statement order within each.
struct HookLabelPair: Hashable {
    let first: String
    let second: String
    init(_ a: String, _ b: String) {
        (first, second) = a <= b ? (a, b) : (b, a)
    }
}

enum HookOrderRule {
    case before(String, String)
    case voids(String)
    case incompatible(error: Bool)
}

struct CachedHookOrder {
    let names: [String]
    let reversed: Bool
    let labels: [String]
}

extension EngineJob {
    func setHookRule(command: String) throws {
        let hooks = command == "DeclareDefaultHookRule" ? "??" : try hookNameArgument()
        let lhs = try hookRuleLabel()
        let relation = command == "ClearHookRule" ? "unrelated" : try textArg()
        let rhs = try hookRuleLabel()
        if hooks == "??", document { throw fail("Default hook rules belong in the preamble") }
        if namedHooks[hooks]?.phase == .completed ||
            (hooks == "begindocument" && documentHooks[.begin]?.phase == .completed) ||
            (hooks == "enddocument" && documentHooks[.end]?.phase == .completed) {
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
        hookRules[hooks, default: [:]][HookLabelPair(lhs, rhs)] = rule
        if hooks == "??" { hookOrderingCache.removeAll() }
        else { hookOrderingCache.removeValue(forKey: hooks) }
    }

    private func hookRuleLabel() throws -> String {
        let label = try hookNameArgument()
        return label == "." ? loader.stack.last?.basename ?? "top-level" : label
    }

    func orderedLabels(_ names: [String], for hook: String, reversed: Bool) throws -> [String] {
        if let cached = hookOrderingCache[hook], cached.names == names, cached.reversed == reversed {
            return cached.labels
        }
        func remember(_ labels: [String]) -> [String] {
            hookOrderingCache[hook] = CachedHookOrder(names: names, reversed: reversed, labels: labels)
            return labels
        }
        var rules = hookRules["??"] ?? [:]
        let localRules = hookRules[hook] ?? [:]
        rules.merge(localRules) { _, local in local }
        guard !rules.isEmpty else { return remember(reversed ? Array(names.reversed()) : names) }
        let ranks = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($0.element, $0.offset) })
        var remaining = Array(repeating: 0, count: names.count)
        var outgoing = Array(repeating: [Int](), count: names.count)
        var hidden = Set<String>()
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
                let message = "Incompatible LaTeX hook labels in " + hook + ": " + names[b] + ", " + names[a]
                if isError { throw fail(message) }
                try recordTranscript(message)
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
