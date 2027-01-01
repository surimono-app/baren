/// A reference is an index in an arena owned by one document.
/// The owner chooses whether each chunk gets a fresh arena.
/// Only scalars may cross the evaluation boundary.
enum LuaValue: Equatable {
    case none
    case boolean(Bool)
    case integer(Int64)
    case float(Double)
    case bytes([UInt8])
    case table(Int)
    case function(Int)
    case operation(LuaOperationTarget)

    var typeName: String {
        switch self {
        case .none: return "nil"
        case .boolean: return "boolean"
        case .integer, .float: return "number"
        case .bytes: return "string"
        case .table: return "table"
        case .function, .operation: return "function"
        }
    }

    var isTrue: Bool {
        switch self {
        case .none, .boolean(false): return false
        default: return true
        }
    }
}

enum LuaOperationTarget: Hashable {
    case host(Int)
    case registerInputBuffer
    case findInputBuffer
}

package struct LuaError: Error, Equatable {
    package enum Stage: String, Sendable { case syntax, runtime, unsupported, limit, permission }
    package let stage: Stage
    package let line: Int
    package let message: String

    /// One-based chunk number in a shared document. A function body
    /// reports the chunk that defined it, even when called from another.
    package let chunk: Int?

    init(_ stage: Stage, _ line: Int, _ message: String, chunk: Int? = nil) {
        self.chunk = chunk
        self.stage = stage
        self.line = line
        self.message = message
    }
}

struct LuaToken: Equatable {
    enum Kind: Equatable {
        case name(String)
        // Keywords, operators and punctuation.
        case symbol(String)
        case literal(LuaValue)
        case eof
    }
    let kind: Kind
    let line: Int
}

/// Charged work and allocation are cumulative across chunks. A host poll
/// may throw its own cancellation or document deadline error unchanged.
final class LuaBudget {
    private(set) var workLeft: Int
    private(set) var bytesLeft: Int
    private let checkpoint: () throws -> Void
    private var stepsUntilPoll = 0
    private(set) var invalidated = false

    init(work: Int, bytes: Int, checkpoint: @escaping () throws -> Void) {
        workLeft = max(0, work)
        bytesLeft = max(0, bytes)
        self.checkpoint = checkpoint
    }

    func charge(_ line: Int, work: Int = 1, bytes: Int = 0) throws {
        guard work >= 0, work <= workLeft else {
            throw LuaError(.limit, line, "Lua work limit exceeded")
        }
        guard bytes >= 0, bytes <= bytesLeft else {
            throw LuaError(.limit, line, "Lua allocation limit exceeded")
        }
        workLeft -= work
        bytesLeft -= bytes
        if work >= stepsUntilPoll {
            stepsUntilPoll = 256
            try poll()
        } else {
            stepsUntilPoll -= work
        }
    }

    // Annotate the innermost interpreter error once. Checkpoint failures
    // invalidate the budget first and must pass through unchanged, even
    // if the host itself threw a LuaError.
    func located(_ error: Error, in chunk: Int?) -> Error {
        guard !invalidated, let chunk, let issue = error as? LuaError,
              issue.chunk == nil else { return error }
        return LuaError(issue.stage, issue.line, issue.message, chunk: chunk)
    }

    func invalidate() {
        invalidated = true
    }

    func poll() throws {
        try requireActive()
        do {
            try checkpoint()
        } catch {
            invalidate()
            throw error
        }
        // The host may invalidate this document inside the checkpoint.
        try requireActive()
    }

    private func requireActive() throws {
        if invalidated { throw LuaError(.permission, 1, "Lua document is no longer active") }
    }
}
