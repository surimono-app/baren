/// Experimental. Names identify operations provided by the owner, never
/// paths or requests to load a module. There is no automatic discovery.
package struct LuaOperation: Equatable, Sendable {
    package let library: String
    package let member: String

    package init(library: String, member: String) {
        self.library = library
        self.member = member
    }
}

// The initializer cannot throw. Keep a deferred error for the first
// execution, without retaining oversized names or the caller's array.
struct LuaOperations {
    let entries: [LuaOperation]
    let error: LuaError?
    var isEmpty: Bool { entries.isEmpty && error == nil }

    init(_ input: [LuaOperation]) {
        guard input.count <= 256 else {
            entries = []
            error = LuaError(.limit, 1, "too many Lua operations")
            return
        }
        var copy: [LuaOperation] = []
        for operation in input {
            guard Self.identifier(operation.library), Self.identifier(operation.member) else {
                entries = []
                error = LuaError(.permission, 1, "invalid Lua operation name")
                return
            }
            copy.append(operation)
        }
        entries = copy
        error = nil
    }

    // Keep names bounded and byte-identical under Swift and Lua equality.
    private static func identifier(_ name: String) -> Bool {
        let bytes = name.utf8.prefix(65)
        return (1...64).contains(bytes.count) && bytes.enumerated().allSatisfy { index, byte in
            byte == 95 || (65...90).contains(byte) || (97...122).contains(byte)
                || (index > 0 && (48...57).contains(byte))
        }
    }
}

/// Experimental. A handler is supplied for a single call. Its arguments and
/// results are scalar values. The owner checks the generation and enforces
/// its own permissions and limits before performing an operation.
package typealias LuaHandler = (UInt64, LuaOperation, [LuaScalar]) throws -> [LuaScalar]

extension LuaBudget {
    // The same conversion and limits apply in either direction, at the
    // document boundary and at calls made from inside a chunk.
    func inputs(_ values: [LuaScalar], at line: Int) throws -> [LuaValue] {
        guard values.count <= 4096 else { throw LuaError(.limit, line, "too many Lua arguments") }
        try charge(line, work: 1 + values.count, bytes: 64 * values.count)
        return try values.map { value -> LuaValue in
            switch value {
            case .none: return .none
            case .boolean(let b): return .boolean(b)
            case .integer(let n): return .integer(n)
            case .float(let d): return .float(d)
            case .bytes(let b):
                try chargeBytes(b, at: line)
                return .bytes(b)
            }
        }
    }

    func outputs(_ values: [LuaValue], at line: Int) throws -> [LuaScalar] {
        guard values.count <= 4096 else { throw LuaError(.limit, line, "too many Lua results") }
        try charge(line, work: 1 + values.count, bytes: 64 * values.count)
        return try values.map { value -> LuaScalar in
            switch value {
            case .none: return .none
            case .boolean(let b): return .boolean(b)
            case .integer(let n): return .integer(n)
            case .float(let d): return .float(d)
            case .bytes(let b):
                try chargeBytes(b, at: line)
                return .bytes(b)
            case .table, .function, .operation:
                throw LuaError(.permission, line, "reference cannot leave the Lua job")
            }
        }
    }

    private func chargeBytes(_ b: [UInt8], at line: Int) throws {
        guard b.count <= 1_048_576 else { throw LuaError(.limit, line, "Lua string too long") }
        try charge(line, work: 1 + b.count, bytes: b.count)
    }
}
