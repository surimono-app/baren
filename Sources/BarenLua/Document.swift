/// The experimental package boundary carries only scalar values. Byte strings
/// are not UTF-8 text. No reference into an execution arena may escape.
package enum LuaScalar: Equatable, Sendable {
    case none
    case boolean(Bool)
    case integer(Int64)
    case float(Double)
    case bytes([UInt8])
}

/// One owner uses a document serially. Work and allocation charges
/// persist between chunks regardless of the selected arena lifetime.
package final class LuaDocument {
    package enum Lifetime {
        case chunk
        case document
    }

    private(set) var shared: LuaVM?
    private var chunks = 0
    package static let interfaceVersion = 1
    package static let languageVersion = "5.3.6"
    private let generation: UInt64
    private let budget: LuaBudget
    private var running = false

    /// The owner supplies the deadline, cancellation and permission checks.
    /// A stricter limit wins over the interpreter's per-document ceilings.
    package init(generation: UInt64, work: Int, bytes: Int, lifetime: Lifetime = .chunk,
                 checkpoint: @escaping () throws -> Void) {
        self.generation = generation
        budget = LuaBudget(work: min(work, 8_000_000), bytes: min(bytes, 16 * 1_048_576),
                           checkpoint: checkpoint)
        if lifetime == .document { shared = LuaVM(budget: budget) }
    }

    package func invalidate() {
        budget.invalidate()
        shared = nil
    }

    package func evaluate(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar] = []) throws -> [LuaScalar] {
        try run(source, generation: generation, arguments: arguments, discardResults: false)
    }

    // This form does not export results, including references. Use it
    // only when the caller requests statement effects rather than values.
    package func execute(_ source: [UInt8], generation: UInt64) throws {
        _ = try run(source, generation: generation, arguments: [], discardResults: true)
    }

    private func run(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar],
                     discardResults: Bool) throws -> [LuaScalar] {
        guard generation == self.generation else { throw LuaError(.permission, 1, "stale Lua document") }
        guard !running else { throw LuaError(.permission, 1, "reentrant Lua execution") }
        running = true
        defer { running = false }
        // Every successful call consumes work. A failed shared call
        // closes the document, so the counter cannot outlive that limit.
        if shared != nil { chunks += 1 }
        let number = shared == nil ? nil : chunks
        do {
            return try process(source, arguments, discardResults, number)
        } catch {
            // A failed call might have already changed shared tables.
            // Never make that partial state observable by a later call.
            let issue = budget.located(error, in: number)
            if shared != nil { invalidate() }
            throw issue
        }
    }

    private func process(_ source: [UInt8], _ arguments: [LuaScalar], _ discardResults: Bool,
                         _ number: Int?) throws -> [LuaScalar] {
        try budget.poll()
        guard arguments.count <= 4096 else { throw LuaError(.limit, 1, "too many Lua arguments") }
        try budget.charge(1, work: 1 + arguments.count, bytes: 64 * arguments.count)
        let inputs = try arguments.map { value -> LuaValue in
            switch value {
            case .none: return .none
            case .boolean(let b): return .boolean(b)
            case .integer(let n): return .integer(n)
            case .float(let d): return .float(d)
            case .bytes(let b):
                try chargeBytes(b)
                return .bytes(b)
            }
        }
        let vm = shared ?? LuaVM(budget: budget)
        let values = try vm.run(source, arguments: inputs, discardResults: discardResults, chunk: number)
        try budget.charge(1, work: 1 + values.count, bytes: 64 * values.count)
        let result = try values.map { value -> LuaScalar in
            switch value {
            case .none: return .none
            case .boolean(let b): return .boolean(b)
            case .integer(let n): return .integer(n)
            case .float(let d): return .float(d)
            case .bytes(let b):
                try chargeBytes(b)
                return .bytes(b)
            case .table, .function:
                throw LuaError(.permission, 1, "reference cannot leave the Lua job")
            }
        }
        try budget.poll()
        return result
    }

    private func chargeBytes(_ b: [UInt8]) throws {
        guard b.count <= 1_048_576 else { throw LuaError(.limit, 1, "Lua string too long") }
        try budget.charge(1, work: 1 + b.count, bytes: b.count)
    }
}
