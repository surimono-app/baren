/// The experimental package boundary carries only scalar values. Byte strings
/// are not UTF-8 text. No reference into an execution arena may escape.
package enum LuaScalar: Equatable, Sendable {
    case none
    case boolean(Bool)
    case integer(Int64)
    case float(Double)
    case bytes([UInt8])
}

/// One owner uses a document serially. Every chunk starts with a fresh
/// environment and arena. Work and allocation charges persist between chunks.
package final class LuaDocument {
    package static let interfaceVersion = 1
    package static let languageVersion = "5.3.6"
    private let generation: UInt64
    private let budget: LuaBudget
    private var running = false

    /// The owner supplies the deadline, cancellation and permission checks.
    /// A stricter limit wins over the interpreter's per-document ceilings.
    package init(generation: UInt64, work: Int, bytes: Int, checkpoint: @escaping () throws -> Void) {
        self.generation = generation
        budget = LuaBudget(work: min(work, 8_000_000), bytes: min(bytes, 16 * 1_048_576),
                           checkpoint: checkpoint)
    }

    package func invalidate() {
        budget.invalidate()
    }

    package func evaluate(_ source: [UInt8], generation: UInt64, arguments: [LuaScalar] = []) throws -> [LuaScalar] {
        guard generation == self.generation else { throw LuaError(.permission, 1, "stale Lua document") }
        guard !running else { throw LuaError(.permission, 1, "reentrant Lua execution") }
        running = true
        defer { running = false }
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
        let values = try LuaVM.run(source, arguments: inputs, budget: budget)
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
