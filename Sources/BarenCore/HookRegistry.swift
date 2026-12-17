// LaTeX's one-shot document hooks group code by the file that registered
// it. Unlabelled document code runs after all class and package contributions.
enum DocumentHookKind: String {
    case begin = "begindocument"
    case end = "enddocument"
}

struct DocumentHook {
    enum Phase { case pending, running, completed }
    enum Compilation { case automatic, topLevelOnly, withLabels }
    struct Contribution {
        let tokens: [TeXToken]
        let usesArguments: Bool
    }

    fileprivate(set) var phase = Phase.pending
    fileprivate(set) var declaredReversed: Bool?
    fileprivate(set) var argumentCount: Int?
    private(set) var names: [String] = []
    private var fromFile: [String: [Contribution]] = [:]
    private var fromDocument: [Contribution] = []
    fileprivate(set) var nextContributions: [Contribution] = []

    init(reversed: Bool? = nil, argumentCount: Int? = nil) {
        self.declaredReversed = reversed
        self.argumentCount = argumentCount
    }

    fileprivate mutating func add(_ tokens: [TeXToken], file: String?, usesArguments: Bool = false) {
        let contribution = Contribution(tokens: tokens, usesArguments: usesArguments)
        if let file {
            if fromFile[file] == nil { names.append(file) }
            fromFile[file, default: []].append(contribution)
        } else {
            fromDocument.append(contribution)
        }
    }

    var hasContributions: Bool { !names.isEmpty || !fromDocument.isEmpty }

    // A removal changes the code pool, not the hook's declaration or one-time
    // state. The wildcard also removes next-use code, as the LaTeX kernel does.
    fileprivate mutating func remove(label: String) -> Bool {
        if label == "*" {
            names.removeAll()
            fromFile.removeAll()
            fromDocument.removeAll()
            nextContributions.removeAll()
            return true
        }
        if label == "top-level" {
            fromDocument.removeAll()
            return true
        }
        guard fromFile.removeValue(forKey: label) != nil else { return false }
        names.removeAll { $0 == label }
        return true
    }

    func contributions(labels: [String], reversed: Bool) -> [Contribution] {
        let ordered = labels.flatMap { fromFile[$0] ?? [] }
        return reversed ? fromDocument + ordered : ordered + fromDocument
    }

    fileprivate mutating func start() {
        self = DocumentHook()
        phase = .running
    }
}

/// Registration and one-time state live for a whole job, outside TeX
/// groups. The engine still scans arguments and executes the returned code.
struct HookRegistry {
    enum Registration { case stored, runNow, cannotSupplyArguments }

    private var named = [
        "label": DocumentHook(reversed: false, argumentCount: 1),
        "selectfont": DocumentHook(reversed: false, argumentCount: 0),
        "expand@font@defaults": DocumentHook(reversed: false, argumentCount: 0),
        "bfseries": DocumentHook(reversed: false, argumentCount: 0),
        "bfseries/defaults": DocumentHook(reversed: false, argumentCount: 0),
        "mdseries": DocumentHook(reversed: false, argumentCount: 0),
        "mdseries/defaults": DocumentHook(reversed: false, argumentCount: 0),
        "shipout": DocumentHook(reversed: false, argumentCount: 0),
        "shipout/before": DocumentHook(reversed: false, argumentCount: 0),
        "shipout/foreground": DocumentHook(reversed: false, argumentCount: 0),
        "shipout/background": DocumentHook(reversed: false, argumentCount: 0),
        "shipout/after": DocumentHook(reversed: false, argumentCount: 0)
    ]
    // Permanent document code and ordinary next-use code have separate
    // lifetimes, even when the hook names are the same.
    private var document: [DocumentHookKind: DocumentHook] = [:]
    var ordering = HookOrdering()

    subscript(_ name: String) -> DocumentHook? { named[name] }
    func documentHook(_ kind: DocumentHookKind) -> DocumentHook? { document[kind] }

    var forRunningHead: HookRegistry {
        var result = self
        result.ordering = ordering.uncached
        return result
    }

    func isCompleted(_ name: String) -> Bool {
        if named[name]?.phase == .completed { return true }
        guard let kind = DocumentHookKind(rawValue: name) else { return false }
        return document[kind]?.phase == .completed
    }

    mutating func register(_ name: String, tokens: [TeXToken], label: String?,
                           usesArguments: Bool = false) -> Registration {
        let kind = DocumentHookKind(rawValue: name)
        if usesArguments && (kind != nil || named[name]?.phase == .completed) { return .cannotSupplyArguments }
        ordering.invalidate(name)
        if let kind {
            guard document[kind, default: DocumentHook()].phase == .pending else { return .runNow }
            document[kind, default: DocumentHook()].add(tokens, file: label)
        } else {
            guard named[name]?.phase != .completed else { return .runNow }
            named[name, default: DocumentHook()].add(tokens, file: label, usesArguments: usesArguments)
        }
        return .stored
    }

    mutating func remove(_ name: String, label: String) -> Bool {
        let removed: Bool
        if let kind = DocumentHookKind(rawValue: name) {
            removed = document[kind, default: DocumentHook()].remove(label: label)
            if label == "*" { clearNext(name) }
        } else {
            removed = named[name]?.remove(label: label) ?? false
        }
        if removed { ordering.invalidate(name) }
        return removed
    }

    mutating func declare(_ name: String, reversed: Bool, argumentCount: Int) {
        var pending = named[name] ?? DocumentHook()
        pending.declaredReversed = reversed
        pending.argumentCount = argumentCount
        named[name] = pending
        ordering.invalidate(name)
    }

    mutating func addNext(_ name: String, tokens: [TeXToken], usesArguments: Bool) {
        named[name, default: DocumentHook()].nextContributions.append(.init(tokens: tokens, usesArguments: usesArguments))
    }

    mutating func clearNext(_ name: String) {
        named[name]?.nextContributions.removeAll()
    }

    mutating func completeOnce(_ name: String) {
        let current = named[name]
        var finished = DocumentHook(reversed: current?.declaredReversed, argumentCount: current?.argumentCount)
        finished.phase = .completed
        finished.nextContributions = current?.nextContributions ?? []
        named[name] = finished
    }

    mutating func start(_ kind: DocumentHookKind) {
        document[kind, default: DocumentHook()].start()
    }

    mutating func finish(_ kind: DocumentHookKind) {
        document[kind, default: DocumentHook()].phase = .completed
    }
}
