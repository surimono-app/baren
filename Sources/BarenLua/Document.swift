/// The experimental package boundary carries only scalar values. Byte strings
/// are not UTF-8 text. No reference into an execution arena may escape.
package enum LuaScalar: Equatable, Sendable {
    case none
    case boolean(Bool)
    case integer(Int64)
    case float(Double)
    case bytes([UInt8])
}

// One explicitly granted synchronous return from a token list. The owner
// cannot keep the nested entry point, and a nested chunk gets only a normal
// scalar handler. Other public entry points still refuse reentry.
package typealias LuaNestedChunk = ([UInt8], @escaping LuaHandler) throws -> Void
package typealias LuaTokenRunner = (UInt64, [LuaScalar], LuaNestedChunk) throws -> Void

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
    private let lifetime: Lifetime
    private let operations: LuaOperations
    private let inputBufferCallback: Bool
    private let budget: LuaBudget
    private var running = false

    /// The owner supplies the deadline, cancellation and permission checks.
    /// A stricter limit wins over the interpreter's per-document ceilings.
    package init(generation: UInt64, work: Int, bytes: Int, lifetime: Lifetime = .chunk,
                 operations: [LuaOperation] = [], inputBufferCallback: Bool = false,
                 checkpoint: @escaping () throws -> Void) {
        self.operations = LuaOperations(operations)
        self.generation = generation
        self.lifetime = lifetime
        self.inputBufferCallback = inputBufferCallback
        budget = LuaBudget(work: min(work, 8_000_000), bytes: min(bytes, 16 * 1_048_576),
                           checkpoint: checkpoint)
        if lifetime == .document {
            shared = LuaVM(budget: budget, generation: generation, operations: self.operations,
                           inputBufferCallback: inputBufferCallback)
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

    /// Experimental. A handler for tex.runtoks can supply the directlua
    /// chunks found in a prevalidated token register. Do not make this
    /// capability available to the input-line filter or the nested handler.
    package func executeWithTokenRuns(_ source: [UInt8], generation: UInt64,
                                      using handler: @escaping LuaHandler,
                                      tokenRunner: @escaping LuaTokenRunner) throws {
        guard lifetime == .document else {
            throw LuaError(.permission, 1, "Lua token runs require document lifetime")
        }
        try execute(source, generation: generation) { [self] current, operation, arguments in
            guard operation.library == "tex", operation.member == "runtoks" else {
                return try handler(current, operation, arguments)
            }
            try tokenRunner(current, arguments) { bytes, nestedHandler in
                try budget.poll()
                guard running, shared != nil else {
                    throw LuaError(.permission, 1, "inactive Lua token run")
                }
                chunks += 1
                let number = chunks
                do {
                    _ = try process(bytes, [], true, number, nestedHandler)
                } catch {
                    let issue = budget.located(error, in: number)
                    invalidate()
                    throw issue
                }
            }
            return []
        }
    }

    /// Experimental. Run the registered process_input_buffer closure on one
    /// physical line. A nil or false registration passes the bytes through.
    package func filterInputLine(_ line: [UInt8], generation: UInt64,
                                 using handler: LuaHandler? = nil) throws -> [UInt8] {
        try checkExecution(generation)
        guard inputBufferCallback else {
            throw LuaError(.permission, 1, "Lua input buffer callback is disabled")
        }
        running = true
        defer { running = false }
        do {
            try budget.poll()
            guard let vm = shared else {
                throw LuaError(.permission, 1, "Lua document is no longer active")
            }
            let result = try vm.filterInputLine(line, handler: handler)
            try budget.poll()
            return result
        } catch {
            invalidate()
            throw error
        }
    }

    private func checkExecution(_ generation: UInt64) throws {
        guard generation == self.generation else { throw LuaError(.permission, 1, "stale Lua document") }
        guard !running else { throw LuaError(.permission, 1, "reentrant Lua execution") }
        guard !inputBufferCallback || lifetime == .document else {
            throw LuaError(.permission, 1, "Lua input buffer callback requires document lifetime")
        }
    }

    private func run(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar],
                     discardResults: Bool, handler: LuaHandler?) throws -> [LuaScalar] {
        try checkExecution(generation)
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
