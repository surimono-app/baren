import BarenCore
import BarenLua

/// Experimental. Each evaluation owns one Lua document and one TeX job.
/// The caller uses this synchronous entry point with in-memory inputs.
package enum LuaTeXRegisters {
    private static let operations = ["getcount", "getdimen", "setcount", "setdimen"].map {
        LuaOperation(library: "tex", member: $0)
    } + ["is_defined", "get_macro"].map {
        LuaOperation(library: "token", member: $0)
    }
    private static let global = LuaScalar.bytes(Array("global".utf8))

    package enum Failure: Error, Equatable {
        case permission
        case arguments(String)
        case unsupportedNodeTypeNumber
        case dispatchLimit
    }

    package static func evaluate(
        entry: String, files: [String: String], generation: UInt64, nodeMetadata: Bool = false,
        inputBufferCallback: Bool = false, tokenRuns: Bool = false,
        work: Int = 8_000_000, bytes: Int = 16 * 1_048_576, checkpoint: @escaping () throws -> Void
    ) throws -> EngineResult {
        try run(entry: entry, files: files, generation: generation, nodeMetadata: nodeMetadata,
                inputBufferCallback: inputBufferCallback, tokenRuns: tokenRuns, registry: nil,
                work: work, bytes: bytes, checkpoint: checkpoint)
    }

    /// Experimental. Load only the font bytes supplied for this generation.
    /// A failed job publishes no IDs, metrics, or partially executed result.
    package static func evaluateWithFonts(
        entry: String, files: [String: String], generation: UInt64, fonts: LuaFontInputs,
        nodeMetadata: Bool = false, inputBufferCallback: Bool = false, tokenRuns: Bool = false,
        work: Int = 8_000_000, bytes: Int = 16 * 1_048_576, checkpoint: @escaping () throws -> Void
    ) throws -> LuaFontJob {
        let registry = try LuaFontRegistry(fonts, generation: generation)
        try checkpoint()
        let result = try run(entry: entry, files: files, generation: generation, nodeMetadata: nodeMetadata,
                             inputBufferCallback: inputBufferCallback, tokenRuns: tokenRuns, registry: registry,
                             work: work, bytes: bytes, checkpoint: checkpoint)
        try checkpoint()
        return LuaFontJob(generation: generation, result: result, fonts: registry.fonts)
    }

    private static func run(
        entry: String, files: [String: String], generation: UInt64, nodeMetadata: Bool,
        inputBufferCallback: Bool, tokenRuns: Bool, registry: LuaFontRegistry?,
        work: Int, bytes: Int, checkpoint: @escaping () throws -> Void
    ) throws -> EngineResult {
        var enabled = nodeMetadata ? operations + LuaTeXNodeMetadata.operations : operations
        if registry != nil { enabled += LuaFontRegistry.operations }
        if tokenRuns { enabled.append(LuaOperation(library: "tex", member: "runtoks")) }
        let document = LuaDocument(generation: generation, work: work, bytes: bytes, lifetime: .document,
                                   operations: enabled, inputBufferCallback: inputBufferCallback, checkpoint: checkpoint)
        defer { document.invalidate() }
        var remaining = 4_096
        func handler(_ registers: ExperimentalTeXRegisters) -> LuaHandler {
            { current, operation, arguments in
                guard current == generation else { throw Failure.permission }
                guard remaining > 0 else { throw Failure.dispatchLimit }
                remaining -= 1
                switch (operation.library, operation.member) {
                case ("tex", "getcount"): return try read(.count, operation, arguments, registers)
                case ("tex", "getdimen"): return try read(.dimen, operation, arguments, registers)
                case ("tex", "setcount"): return try write(.count, operation, arguments, registers)
                case ("tex", "setdimen"): return try write(.dimen, operation, arguments, registers)
                case ("luaotfload", _), ("font", _):
                    guard let registry else { throw Failure.permission }
                    return try registry.evaluate(operation, arguments, checkpoint: checkpoint)
                case ("node", _) where nodeMetadata:
                    return try LuaTeXNodeMetadata.evaluate(operation.member, arguments)
                case ("token", _): return try queryToken(operation, arguments, registers, checkpoint: checkpoint)
                default: throw Failure.permission
                }
            }
        }
        var filter: ExperimentalLuaLineFilter?
        if inputBufferCallback {
            filter = { line, registers in
                try document.filterInputLine(line, generation: generation, using: handler(registers))
            }
        }
        return try TeXEngine.evaluateWithLuaChunks(entry: entry, files: files, filterInputLine: filter) { source, registers in
            if tokenRuns {
                try document.executeWithTokenRuns(source, generation: generation, using: handler(registers)) {
                    current, arguments, execute in
                    guard current == generation else { throw Failure.permission }
                    guard remaining > 0 else { throw Failure.dispatchLimit }
                    remaining -= 1
                    guard arguments.count == 1, let number = integer(arguments[0]) else {
                        throw Failure.arguments("runtoks")
                    }
                    try registers.runTokenList(number) { chunk, access in
                        try execute(chunk, handler(access))
                    }
                }
            } else {
                try document.execute(source, generation: generation, using: handler(registers))
            }
        }
    }

    static func queryToken(
        _ operation: LuaOperation, _ arguments: [LuaScalar], _ registers: ExperimentalTeXRegisters,
        checkpoint: () throws -> Void
    ) throws -> [LuaScalar] {
        let name: [UInt8]?
        if case .bytes(let bytes)? = arguments.first { name = bytes } else { name = nil }
        switch (operation.library, operation.member) {
        case ("token", "is_defined"):
            return [.boolean(try registers.tokenIsDefined(name))]
        case ("token", "get_macro"):
            guard let bytes = try registers.tokenMacro(name, checkpoint: checkpoint) else { return [] }
            return [.bytes(bytes)]
        default:
            throw Failure.permission
        }
    }

    private static func read(
        _ kind: ExperimentalTeXRegisters.Kind, _ operation: LuaOperation, _ arguments: [LuaScalar],
        _ registers: ExperimentalTeXRegisters
    ) throws -> [LuaScalar] {
        guard arguments.count == 1, let index = integer(arguments[0]) else {
            throw Failure.arguments(operation.member)
        }
        return [.integer(try registers.read(kind, at: index))]
    }

    private static func write(
        _ kind: ExperimentalTeXRegisters.Kind, _ operation: LuaOperation, _ arguments: [LuaScalar],
        _ registers: ExperimentalTeXRegisters
    ) throws -> [LuaScalar] {
        let explicitlyGlobal = arguments.count == 3 && arguments[0] == global
        let offset = explicitlyGlobal ? 1 : 0
        guard arguments.count == offset + 2, let index = integer(arguments[offset]),
              let value = integer(arguments[offset + 1]) else {
            throw Failure.arguments(operation.member)
        }
        try registers.write(kind, at: index, value: value, explicitlyGlobal: explicitlyGlobal)
        return []
    }

    private static func integer(_ value: LuaScalar) -> Int64? {
        switch value {
        case .integer(let number): return number
        case .float(let number): return Int64(exactly: number)
        default: return nil
        }
    }
}
