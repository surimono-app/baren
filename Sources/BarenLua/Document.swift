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
    private let operations: LuaOperations
    private let budget: LuaBudget
    private var running = false

    /// The owner supplies the deadline, cancellation and permission checks.
    /// A stricter limit wins over the interpreter's per-document ceilings.
    package init(generation: UInt64, work: Int, bytes: Int, lifetime: Lifetime = .chunk,
                 operations: [LuaOperation] = [], checkpoint: @escaping () throws -> Void) {
        self.operations = LuaOperations(operations)
        self.generation = generation
        budget = LuaBudget(work: min(work, 8_000_000), bytes: min(bytes, 16 * 1_048_576),
                           checkpoint: checkpoint)
        if lifetime == .document {
            shared = LuaVM(budget: budget, generation: generation, operations: self.operations)
        }
    }

    package func invalidate() {
        budget.invalidate()
        shared = nil
    }

    package func evaluate(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar] = []) throws -> [LuaScalar] {
        try run(source, generation: generation, arguments: arguments, discardResults: false, handler: nil)
    }

    // This form does not export results, including references. Use it
    // only when the caller requests statement effects rather than values.
    package func execute(_ source: [UInt8], generation: UInt64) throws {
        _ = try run(source, generation: generation, arguments: [], discardResults: true, handler: nil)
    }

    /// Experimental. A previously saved Lua function can call only the
    /// handler supplied for the current execution. It cannot retain an owner.
    package func evaluate(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar] = [],
                          using handler: @escaping LuaHandler) throws -> [LuaScalar] {
        try run(source, generation: generation, arguments: arguments, discardResults: false, handler: handler)
    }

    package func execute(_ source: [UInt8], generation: UInt64, using handler: @escaping LuaHandler) throws {
        _ = try run(source, generation: generation, arguments: [], discardResults: true, handler: handler)
    }

    private func run(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar],
                     discardResults: Bool, handler: LuaHandler?) throws -> [LuaScalar] {
        guard generation == self.generation else { throw LuaError(.permission, 1, "stale Lua document") }
        guard !running else { throw LuaError(.permission, 1, "reentrant Lua execution") }
        running = true
        defer { running = false }
        // Every successful call consumes work. A failed shared call
        // closes the document, so the counter cannot outlive that limit.
        if shared != nil { chunks += 1 }
        let number = shared == nil ? nil : chunks
        do {
            return try process(source, arguments, discardResults, number, handler)
        } catch {
            // A failed call may already have changed shared tables or
            // owner state. Never run another chunk with partial effects.
            let issue = budget.located(error, in: number)
            if shared != nil || !operations.isEmpty { invalidate() }
            throw issue
        }
    }

    private func process(_ source: [UInt8], _ arguments: [LuaScalar], _ discardResults: Bool,
                         _ number: Int?, _ handler: LuaHandler?) throws -> [LuaScalar] {
        try budget.poll()
        let inputs = try budget.inputs(arguments, at: 1)
        let vm = shared ?? LuaVM(budget: budget, generation: generation, operations: operations)
        let values = try vm.run(source, arguments: inputs, discardResults: discardResults,
                                chunk: number, handler: handler)
        let result = try budget.outputs(values, at: 1)
        try budget.poll()
        return result
    }
}
