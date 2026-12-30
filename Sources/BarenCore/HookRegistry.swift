// LaTeX's one-shot document hooks group code by the file that registered
// it. Unlabelled document code runs after all class and package contributions.
enum DocumentHookKind: String {
    case begin = "begindocument"
    case end = "enddocument"
}

// A labelled contribution keeps its spelling for diagnostics. Ordinary
// jobs group canonically equivalent labels as before. XeTeX also compares
// their scalar sequences, including when removing code or applying rules.
struct HookLabel: Hashable, ExpressibleByStringLiteral {
    let text: String
    private let exact: XeControlName?

    init(_ text: String, using names: TeXControlNames) {
        self.text = text
        exact = names == .xeTeX ? XeControlName(spelling: text) : nil
    }

    init(stringLiteral value: String) {
        self.init(value, using: .ordinary)
    }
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
    private(set) var names: [HookLabel] = []
    private var fromFile: [HookLabel: [Contribution]] = [:]
    private var fromDocument: [Contribution] = []
    fileprivate(set) var nextContributions: [Contribution] = []

    init(reversed: Bool? = nil, argumentCount: Int? = nil) {
        self.declaredReversed = reversed
        self.argumentCount = argumentCount
    }

    fileprivate mutating func add(_ tokens: [TeXToken], file: HookLabel?, usesArguments: Bool = false) {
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
    fileprivate mutating func remove(label: HookLabel) -> Bool {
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

    fileprivate var hasCode: Bool { hasContributions || !nextContributions.isEmpty }

    func contributions(labels: [HookLabel], reversed: Bool) -> [Contribution] {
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

    // A kernel declaration fixes order and arity, even before the first
    // contribution. Generic hooks are matched by name but may be declared.
    private static let kernelHooks: [TeXSymbol: DocumentHook] = {
        var hooks = [TeXSymbol.control("label"): DocumentHook(reversed: false, argumentCount: 1)]
        for name in [
            "selectfont", "expand@font@defaults", "bfseries", "bfseries/defaults",
            "mdseries", "mdseries/defaults", "rmfamily", "sffamily", "ttfamily", "normalfont",
            "shipout", "shipout/before", "shipout/foreground", "shipout/background",
            "shipout/after", "shipout/firstpage", "shipout/lastpage",
            "para/begin",
            "begindocument", "begindocument/before", "begindocument/end", "enddocument",
            "enddocument/afterlastpage", "enddocument/afteraux", "enddocument/info", "enddocument/end",
            "class/before", "package/before", "file/before", "include/before", "include/excluded"
        ] {
            hooks[.control(name)] = DocumentHook(reversed: false, argumentCount: 0)
        }
        for name in ["class/after", "package/after", "file/after", "include/end", "include/after"] {
            hooks[.control(name)] = DocumentHook(reversed: true, argumentCount: 0)
        }
        return hooks
    }()
    private var named = HookRegistry.kernelHooks

    // This guard is read before every token in the paragraph entry path.
    private(set) var startsParagraph = false

    private mutating func updateParagraphFlag(_ name: String) {
        if name == "para/begin" { startsParagraph = named[controlNames.symbol(name)]?.hasCode == true }
    }

    // Permanent document code and ordinary next-use code have separate
    // lifetimes, even when the hook names are the same.
    private var document: [DocumentHookKind: DocumentHook] = [:]
    var ordering = HookOrdering()
    // Contributions, ordering rules and cached orders all use the same key.
    var controlNames: TeXControlNames {
        get { ordering.controlNames }
        set { ordering.controlNames = newValue }
    }

    subscript(_ name: String) -> DocumentHook? { named[controlNames.symbol(name)] }
    func documentHook(_ kind: DocumentHookKind) -> DocumentHook? { document[kind] }

    var forRunningHead: HookRegistry {
        var result = self
        result.ordering = ordering.uncached
        return result
    }

    // An explicit declaration wins. Otherwise the kernel uses the third
    // component for both availability and order, even for nested paths.
    // Consuming a one-time hook does not itself make the hook usable.
    func reversedOrder(for name: String) -> Bool? {
        if let reversed = named[controlNames.symbol(name)]?.declaredReversed { return reversed }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return nil }
        switch parts[0] {
        case "class", "package", "file", "cmd":
            guard ["before", "after"].contains(parts[2]) else { return nil }
        case "env":
            guard ["before", "begin", "end", "after"].contains(parts[2]) else { return nil }
        case "include":
            switch parts[2] {
            case "before", "excluded": return false
            case "end", "after": return true
            default: return nil
            }
        default: return nil
        }
        return parts[2] == "after"
    }

    func isCompleted(_ name: String) -> Bool {
        if named[controlNames.symbol(name)]?.phase == .completed { return true }
        guard let kind = DocumentHookKind(rawValue: name) else { return false }
        return document[kind]?.phase == .completed
    }

    mutating func register(_ name: String, tokens: [TeXToken], label: String?,
                           usesArguments: Bool = false) -> Registration {
        defer { updateParagraphFlag(name) }
        let kind = DocumentHookKind(rawValue: name)
        if usesArguments && (kind != nil || named[controlNames.symbol(name)]?.phase == .completed) { return .cannotSupplyArguments }
        ordering.invalidate(name)
        let label = label.map { HookLabel($0, using: controlNames) }
        if let kind {
            guard document[kind, default: DocumentHook()].phase == .pending else { return .runNow }
            document[kind, default: DocumentHook()].add(tokens, file: label)
        } else {
            guard named[controlNames.symbol(name)]?.phase != .completed else { return .runNow }
            named[controlNames.symbol(name), default: DocumentHook()].add(tokens, file: label, usesArguments: usesArguments)
        }
        return .stored
    }

    mutating func remove(_ name: String, label: String) -> Bool {
        defer { updateParagraphFlag(name) }
        let label = HookLabel(label, using: controlNames)
        let removed: Bool
        if let kind = DocumentHookKind(rawValue: name) {
            removed = document[kind, default: DocumentHook()].remove(label: label)
            if label == "*" { clearNext(name) }
        } else {
            removed = named[controlNames.symbol(name)]?.remove(label: label) ?? false
        }
        if removed { ordering.invalidate(name) }
        return removed
    }

    mutating func declare(_ name: String, reversed: Bool, argumentCount: Int) {
        var pending = named[controlNames.symbol(name)] ?? DocumentHook()
        // Adding code to a generic hook first activates its default order.
        // A later NewHook keeps that order. Declaring it first bypasses it.
        pending.declaredReversed = reversed || (named[controlNames.symbol(name)] != nil && reversedOrder(for: name) == true)
        pending.argumentCount = argumentCount
        named[controlNames.symbol(name)] = pending
        ordering.invalidate(name)
    }

    mutating func addNext(_ name: String, tokens: [TeXToken], usesArguments: Bool) {
        named[controlNames.symbol(name), default: DocumentHook()].nextContributions.append(.init(tokens: tokens, usesArguments: usesArguments))
        updateParagraphFlag(name)
    }

    mutating func clearNext(_ name: String) {
        named[controlNames.symbol(name)]?.nextContributions.removeAll()
        updateParagraphFlag(name)
    }

    mutating func completeOnce(_ name: String) {
        if let kind = DocumentHookKind(rawValue: name) {
            // A manual call consumes the same code as document entry/exit.
            // Keep next-use code until the permanent code has executed.
            start(kind)
            finish(kind)
            return
        }
        let current = named[controlNames.symbol(name)]
        var finished = DocumentHook(reversed: current?.declaredReversed, argumentCount: current?.argumentCount)
        finished.phase = .completed
        finished.nextContributions = current?.nextContributions ?? []
        named[controlNames.symbol(name)] = finished
        updateParagraphFlag(name)
    }

    mutating func start(_ kind: DocumentHookKind) {
        document[kind, default: DocumentHook()].start()
    }

    mutating func finish(_ kind: DocumentHookKind) {
        document[kind, default: DocumentHook()].phase = .completed
    }
}
