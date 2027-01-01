/// Each arena owns all of its mutable state. Lexical bindings form immutable
/// parent chains with mutable values. Closures retain indexes, never a Swift
/// reference cycle, and cannot see locals introduced after their definition.
final class LuaVM {
    private struct Binding {
        let parent: Int?
        let name: String
        var value: LuaValue
    }

    // A block index is local to its defining chunk. Only a shared
    // document needs to retain compiled code after returning. All its
    // closures from the same chunk can point to one immutable owner.
    private final class Definition {
        let number: Int
        let code: LuaCode

        init(_ number: Int, _ code: LuaCode) {
            self.number = number
            self.code = code
        }
    }

    private struct Closure {
        let definition: Definition?
        let prototype: LuaCode.Prototype
        let environment: Int?
    }

    private enum Key: Hashable {
        case flag(Bool)
        case integer(Int64)
        case float(Double)
        case bytes([UInt8])
        case table(Int)
        case function(Int)
        case operation(LuaOperationTarget)
    }

    // A local may still be live in the register used by GETTABLE or
    // SETTABLE. A computed expression already has its own temporary.
    private enum Operand {
        case live(Int)
        case saved(LuaValue)
    }

    private enum Location {
        case binding(Int)
        case element(Operand, Operand)
    }

    fileprivate enum Result {
        case next
        case stop
        case finish([LuaValue])
    }

    private let budget: LuaBudget
    private let generation: UInt64
    private let operations: LuaOperations
    private let inputBufferCallback: Bool
    private static let inputBufferName = Array("process_input_buffer".utf8)
    private var inputBufferRegistration: LuaValue = .none
    private var handler: LuaHandler?
    private var code = LuaCode()
    private var definition: Definition?
    private var tables = [[Key: LuaValue]]()
    private var closures = [Closure]()
    private var bindings = [Binding]()
    private var environment: Int?
    private var frameStart = 0
    private var extraArguments = [LuaValue]()
    private var depth = 0

    init(budget: LuaBudget, generation: UInt64, operations: LuaOperations, inputBufferCallback: Bool = false) {
        self.generation = generation
        self.operations = operations
        self.budget = budget
        self.inputBufferCallback = inputBufferCallback
    }

    func run(_ source: [UInt8], arguments: [LuaValue], discardResults: Bool,
             chunk: Int?, handler: LuaHandler?) throws -> [LuaValue] {
        // A token register can suspend an outer Lua frame. The new chunk
        // sees the same globals, not the caller's locals or varargs.
        let saved = (self.handler, code, definition, environment, extraArguments, frameStart)
        defer { (self.handler, code, definition, environment, extraArguments, frameStart) = saved }
        self.handler = handler
        try budget.poll()
        code = try LuaParser.parse(source, budget: budget)
        definition = nil
        environment = nil
        extraArguments = arguments
        frameStart = bindings.count
        if let chunk {
            try budget.charge(1, bytes: 128)
            definition = Definition(chunk, code)
        }
        // Every chunk has its own _ENV upvalue. Its initial value is
        // always the arena's global table, even after rebinding _ENV.
        try prepareGlobals()
        try declare("_ENV", .table(0), at: 1)
        frameStart = bindings.count
        let values: [LuaValue]
        switch try block(code.entry) {
        case .finish(let output): values = output
        case .next: values = []
        case .stop: throw LuaError(.runtime, 1, "unexpected break")
        }
        if discardResults {
            try budget.poll()
            return []
        }
        for value in values {
            try budget.charge(1)
            switch value {
            case .function, .table, .operation:
                throw LuaError(.permission, 1, "reference cannot leave the Lua job")
            default: break
            }
        }
        try budget.poll()
        return values
    }

    func filterInputLine(_ bytes: [UInt8], handler: LuaHandler?) throws -> [UInt8] {
        try prepareGlobals()
        try budget.charge(1)
        let function = inputBufferRegistration
        guard case .function = function else { return bytes }

        try checkInputLine(bytes)
        let arguments = try budget.inputs([.bytes(bytes)], at: 1)
        self.handler = handler
        defer { self.handler = nil }
        try budget.poll()
        let values = try invoke(function, arguments, 1)
        guard values.count == 1 else {
            throw LuaError(.runtime, 1, "Lua input buffer callback must return one string")
        }
        let result = try budget.outputs(values, at: 1)
        guard case .bytes(let replacement) = result[0] else {
            throw LuaError(.runtime, 1, "Lua input buffer callback must return one string")
        }
        try checkInputLine(replacement)
        return replacement
    }

    private func checkInputLine(_ bytes: [UInt8]) throws {
        guard bytes.count <= 1_048_576 else {
            throw LuaError(.limit, 1, "Lua input buffer line exceeds 1 MiB")
        }
        for start in stride(from: 0, to: bytes.count, by: 4096) {
            let end = min(start + 4096, bytes.count)
            try budget.charge(1, work: end - start)
            guard bytes[start..<end].allSatisfy({ $0 < 128 && $0 != 0 && $0 != 10 && $0 != 13 }) else {
                throw LuaError(.runtime, 1, "Lua input buffer line must be ASCII without NUL, LF or CR")
            }
        }
    }

    private func push(_ line: Int) throws {
        try budget.charge(line)
        guard depth < 48 else { throw LuaError(.limit, line, "Lua stack limit exceeded") }
        depth += 1
    }

    private func declare(_ name: String, _ value: LuaValue, at line: Int) throws {
        try budget.charge(line, bytes: 160)
        bindings.append(Binding(parent: environment, name: name, value: value))
        environment = bindings.count - 1
    }

    private func binding(_ name: String, at line: Int) throws -> Int? {
        var node = environment
        while let id = node {
            try budget.charge(line, work: name.utf8.count + 1)
            if bindings[id].name == name { return id }
            node = bindings[id].parent
        }
        return nil
    }

    private func closure(_ prototype: LuaCode.Prototype, at line: Int) throws -> LuaValue {
        try budget.charge(line, bytes: 160)
        closures.append(Closure(definition: definition, prototype: prototype, environment: environment))
        return .function(closures.count - 1)
    }

    private func key(_ v: LuaValue, line: Int, write: Bool) throws -> Key? {
        switch v {
        case .none:
            if write { throw LuaError(.runtime, line, "table index is nil") }
            return nil
        case .boolean(let b): return .flag(b)
        case .integer(let n): return .integer(n)
        case .float(let d):
            if d.isNaN {
                if write { throw LuaError(.runtime, line, "table index is NaN") }
                return nil
            }
            if let n = Int64(exactly: d) { return .integer(n) }
            return .float(d)
        case .bytes(let b):
            try budget.charge(line, work: 1 + b.count)
            return .bytes(b)
        case .table(let t): return .table(t)
        case .function(let f): return .function(f)
        case .operation(let i): return .operation(i)
        }
    }

    private func global(_ name: String, _ line: Int) throws -> (table: Operand, field: [UInt8]) {
        guard let e = try binding("_ENV", at: line) else {
            throw LuaError(.runtime, line, "missing Lua environment")
        }
        try budget.charge(line, work: 1 + name.utf8.count, bytes: 64 + name.utf8.count)
        return (.live(e), Array(name.utf8))
    }

    private func readGlobal(_ name: String, _ line: Int) throws -> LuaValue {
        let (object, field) = try global(name, line)
        let table = try tableID(object, line)
        return tables[table][.bytes(field)] ?? .none
    }

    private func operand(_ expr: Int, table: Bool, line: Int) throws -> Operand {
        var id = expr
        // Unwrap parentheses when looking for a live local. If a test
        // always selects its right operand, execute that test exactly once
        // and continue resolving the right operand in the same way.
        var remaining = expr
        scan: while true {
            switch code.expressions[id].op {
            case .single(let inner):
                try budget.charge(line)
                id = inner
            case .selected(let test, let right):
                try budget.charge(line)
                _ = try one(test)
                remaining = right
                id = right
            default: break scan
            }
        }
        if case .variable(let name) = code.expressions[id].op {
            try budget.charge(line)
            guard let i = try binding(name, at: line) else {
                return .saved(try readGlobal(name, code.expressions[id].line))
            }
            // An outer variable used as a key, or explicitly evaluated
            // inside parentheses, must first be loaded into this frame.
            if i >= frameStart || (table && expr == id) { return .live(i) }
            return .saved(bindings[i].value)
        }
        return .saved(try one(remaining))
    }

    private func resolve(_ operand: Operand) -> LuaValue {
        switch operand {
        case .live(let i): return bindings[i].value
        case .saved(let v): return v
        }
    }

    private func tableID(_ operand: Operand, _ line: Int) throws -> Int {
        let value = resolve(operand)
        guard case .table(let t) = value else {
            throw LuaError(.runtime, line, "attempt to index a \(value.typeName) value")
        }
        return t
    }

    private func destinations(_ targets: [Int], _ line: Int) throws -> [Location] {
        try budget.charge(line, bytes: 160 * targets.count)
        var output = [Location]()
        output.reserveCapacity(targets.count)
        for id in targets {
            switch code.expressions[id].op {
            case .variable(let name):
                guard let i = try binding(name, at: line) else {
                    let (object, field) = try global(name, line)
                    output.append(.element(object, .saved(.bytes(field))))
                    continue
                }
                // Stores run right to left. When a later target replaces a
                // slot used by an earlier indexed target, save its value
                // now, before the next target or any RHS can mutate it.
                for j in output.indices {
                    try budget.charge(line)
                    guard case let .element(table, key) = output[j] else { continue }
                    var a = table, b = key
                    if case .live(i) = table { a = .saved(bindings[i].value) }
                    if case .live(i) = key { b = .saved(bindings[i].value) }
                    output[j] = .element(a, b)
                }
                output.append(.binding(i))
            case let .index(base, index):
                let table = try operand(base, table: true, line: line)
                let key = try operand(index, table: false, line: line)
                output.append(.element(table, key))
            default: throw LuaError(.runtime, line, "invalid target")
            }
        }
        return output
    }

    private func assign(_ to: Location, _ value: LuaValue, _ line: Int) throws {
        try budget.charge(line)
        switch to {
        case .binding(let i): bindings[i].value = value
        case let .element(base, index):
            let table = try tableID(base, line)
            guard let k = try key(resolve(index), line: line, write: true) else {
                throw LuaError(.runtime, line, "invalid table index")
            }
            if tables[table][k] == nil { try budget.charge(line, bytes: 224) }
            tables[table][k] = value == .none ? nil : value
        }
    }

    // Operations are immutable job-local identities. The Lua tables that
    // contain them remain ordinary mutable tables. Never recreate a field
    // that Lua has removed or replaced in a shared environment.
    private func prepareGlobals() throws {
        guard tables.isEmpty else { return }
        try budget.charge(1, bytes: 144)
        tables.append([:])
        if let error = operations.error { throw error }
        for (index, operation) in operations.entries.enumerated() {
            try installOperation(.host(index), library: operation.library, member: operation.member)
        }
        if inputBufferCallback {
            try installOperation(.registerInputBuffer, library: "callback", member: "register")
            try installOperation(.findInputBuffer, library: "callback", member: "find")
        }
    }

    private func installOperation(_ target: LuaOperationTarget, library: String, member: String) throws {
        try budget.charge(1, work: 129, bytes: 384)
        let libraryKey = Key.bytes(Array(library.utf8))
        let memberKey = Key.bytes(Array(member.utf8))
        let table: Int
        if case .table(let id)? = tables[0][libraryKey] {
            table = id
        } else {
            try budget.charge(1, bytes: 368)
            table = tables.count
            tables.append([:])
            tables[0][libraryKey] = .table(table)
        }
        guard tables[table][memberKey] == nil else {
            throw LuaError(.permission, 1, "duplicate Lua operation")
        }
        tables[table][memberKey] = .operation(target)
    }

    private func accessInputBufferCallback(_ values: [LuaValue], register: Bool, _ line: Int) throws -> [LuaValue] {
        try budget.charge(line, work: 1 + values.count)
        guard values.count == (register ? 2 : 1), case .bytes(let name) = values[0] else {
            throw LuaError(.runtime, line, "invalid Lua callback arguments")
        }
        try budget.charge(line, work: 1 + name.count, bytes: 80)
        guard name == Self.inputBufferName else {
            throw LuaError(.runtime, line, "unknown Lua callback event")
        }
        if register {
            switch values[1] {
            case .function, .boolean(false), .none:
                inputBufferRegistration = values[1]
                // LuaTeX and LuaHBTeX 1.18.0 assign this event number
                // independently of the identity or lifetime of its closure.
                return [.integer(28)]
            default:
                throw LuaError(.runtime, line, "Lua callback must be a Lua function, false or nil")
            }
        }
        return [inputBufferRegistration]
    }

    private func dispatch(_ id: Int, _ values: [LuaValue], _ line: Int) throws -> [LuaValue] {
        guard let handler else {
            throw LuaError(.permission, line, "Lua operation has no active handler")
        }
        let arguments = try budget.outputs(values, at: line)
        try budget.poll()
        let result: [LuaScalar]
        do {
            result = try handler(generation, operations.entries[id], arguments)
        } catch {
            // As with a failed checkpoint, do not rewrite host errors or
            // retry a call that could already have changed external state.
            budget.invalidate()
            throw error
        }
        try budget.poll()
        guard result.count <= 4096 else { throw LuaError(.limit, line, "too many Lua results") }
        return try budget.inputs(result, at: line)
    }

    private func invoke(_ value: LuaValue, _ args: [LuaValue], _ line: Int) throws -> [LuaValue] {
        if case .operation(let target) = value {
            switch target {
            case .host(let id): return try dispatch(id, args, line)
            case .registerInputBuffer, .findInputBuffer:
                return try accessInputBufferCallback(args, register: target == .registerInputBuffer, line)
            }
        }
        guard case .function(let id) = value else {
            throw LuaError(.runtime, line, "attempt to call a \(value.typeName) value")
        }
        let saved = (code, definition, environment, extraArguments, frameStart)
        defer { (code, definition, environment, extraArguments, frameStart) = saved }
        frameStart = bindings.count
        let function = closures[id]
        let prototype = function.prototype
        environment = function.environment
        for (n, name) in prototype.parameters.enumerated() {
            try declare(name, n < args.count ? args[n] : .none, at: line)
        }
        let rest = args.dropFirst(prototype.parameters.count)
        try budget.charge(line, work: rest.count + 1, bytes: rest.count * 48)
        extraArguments = prototype.variadic ? Array(rest) : []
        // Argument setup is charged to the caller's line. Switch to the
        // defining chunk only while running the body, including any new
        // closures it creates.
        definition = function.definition
        if let definition { code = definition.code }
        let result: Result
        do {
            result = try block(prototype.body)
        } catch {
            throw budget.located(error, in: definition?.number)
        }
        switch result {
        case .finish(let values): return values
        case .next: return []
        case .stop: throw LuaError(.runtime, line, "unexpected break")
        }
    }

    private func many(_ ids: [Int], line: Int, receiver: LuaValue? = nil) throws -> [LuaValue] {
        var values: [LuaValue] = []
        if let receiver {
            try budget.charge(line, bytes: 80)
            values.append(receiver)
        }
        for (i, id) in ids.enumerated() {
            if i == ids.count - 1 {
                let last = try evaluate(id)
                guard last.count <= 4096 - values.count else {
                    throw LuaError(.limit, line, "too many Lua results")
                }
                try budget.charge(line, work: last.count + 1, bytes: last.count * 80)
                values += last
            } else {
                guard values.count < 4096 else { throw LuaError(.limit, line, "too many Lua results") }
                try budget.charge(line, bytes: 80)
                values.append(try one(id))
            }
        }
        return values
    }

    private func one(_ id: Int) throws -> LuaValue {
        try evaluate(id).first ?? .none
    }

    private func evaluate(_ id: Int) throws -> [LuaValue] {
        let (operation, line) = code.expressions[id]
        try push(line)
        defer { depth -= 1 }
        switch operation {
        case .literal(let v): return [v]
        case .variable(let name):
            if let i = try binding(name, at: line) { return [bindings[i].value] }
            return [try readGlobal(name, line)]
        case .spread: return extraArguments
        case .single(let id): return [try one(id)]
        case let .selected(test, right):
            _ = try one(test)
            return [try one(right)]
        case .unary(let op, let item): return [try unary(op, one(item), line)]
        case let .binary(op, lhs, rhs):
            if op == "and" || op == "or" {
                let a = try one(lhs)
                return [a.isTrue == (op == "and") ? try one(rhs) : a]
            }
            // Concatenation copies the left operand to a temporary before
            // preparing the right side. Arithmetic can still refer directly
            // to a local whose value a call on the right changes.
            let left: Operand = try op == ".." ? .saved(one(lhs)) : operand(lhs, table: false, line: line)
            let right = try one(rhs)
            return [try binary(op, resolve(left), right, line)]
        case let .index(base, index):
            let object = try operand(base, table: true, line: line)
            let indexValue = try one(index)
            let t = try tableID(object, line)
            guard let k = try key(indexValue, line: line, write: false) else { return [.none] }
            return [tables[t][k] ?? .none]
        case .construct(let fields):
            try budget.charge(line, bytes: 144)
            let t = tables.count
            tables.append([:])
            // List fields are written in batches of 50. Keyed fields
            // write immediately, including when a list field has the same key.
            var next: Int64 = 1
            var pending = [LuaValue]()
            func flushList() throws {
                for value in pending {
                    try assign(.element(.saved(.table(t)), .saved(.integer(next))), value, line)
                    next += 1
                }
                pending.removeAll(keepingCapacity: true)
            }
            for (i, field) in fields.enumerated() {
                if let expr = field.key {
                    let k = try operand(expr, table: false, line: line)
                    try assign(.element(.saved(.table(t)), k), one(field.value), field.line)
                } else {
                    let values = i + 1 == fields.count ? try evaluate(field.value) : [try one(field.value)]
                    for v in values {
                        try budget.charge(line, bytes: 80)
                        pending.append(v)
                        if pending.count == 50 { try flushList() }
                    }
                }
            }
            try flushList()
            return [.table(t)]
        case .function(let proto): return [try closure(proto, at: line)]
        case let .call(function, method, args):
            let value = try one(function)
            guard let method else { return try invoke(value, many(args, line: line), line) }
            // Resolve both the method and its receiver once, before any
            // argument can change a local or replace the table entry.
            let table = try tableID(.saved(value), method.line)
            try budget.charge(method.line, work: 1 + method.name.count)
            let callee = tables[table][.bytes(method.name)] ?? .none
            return try invoke(callee, many(args, line: line, receiver: value), line)
        }
    }
}

private extension LuaVM {
    func text(_ v: LuaValue, _ line: Int) throws -> [UInt8] {
        switch v {
        case .bytes(let b): return b
        case .integer(let n):
            try budget.charge(line, work: 20, bytes: 128)
            return Array(String(n).utf8)
        case .float(let d):
            try budget.charge(line, work: 4096, bytes: 8192)
            return Array(LuaNumber.text(d).utf8)
        default: throw LuaError(.runtime, line, "attempt to concatenate a \(v.typeName) value")
        }
    }

    func cost(_ v: LuaValue) -> Int {
        if case .bytes(let b) = v { return b.count }
        return 0
    }

    func unary(_ op: String, _ v: LuaValue, _ line: Int) throws -> LuaValue {
        switch op {
        case "not": return .boolean(!v.isTrue)
        case "#":
            if case .bytes(let b) = v { return .integer(Int64(b.count)) }
            if case .table(let id) = v {
                var size: Int64 = 0
                while tables[id][.integer(size + 1)] != nil {
                    try budget.charge(line)
                    size += 1
                }
                return .integer(size)
            }
            throw LuaError(.runtime, line, "attempt to get length of a \(v.typeName) value")
        case "-":
            if case .integer(let n) = v { return .integer(0 &- n) }
            try budget.charge(line, work: 1 + cost(v))
            if let d = try LuaNumber.real(v, line: line, budget: budget) { return .float(-d) }
            throw LuaError(.runtime, line, "attempt to perform arithmetic on a \(v.typeName) value")
        case "~":
            try budget.charge(line, work: 1 + cost(v))
            return try LuaNumber.binary("~", v, .integer(-1), line: line, budget: budget)
        default: throw LuaError(.runtime, line, "unknown unary operation")
        }
    }

    func binary(_ op: String, _ a: LuaValue, _ b: LuaValue, _ line: Int) throws -> LuaValue {
        try budget.charge(line, work: 1 + cost(a) + cost(b))
        switch op {
        case "..":
            let left = try text(a, line)
            let right = try text(b, line)
            guard left.count <= 1_048_576 - right.count else {
                throw LuaError(.limit, line, "Lua string too long")
            }
            try budget.charge(line, bytes: left.count + right.count + 64)
            return .bytes(left + right)
        case "==", "~=":
            let same = a == b || LuaNumber.compare(a, b) == 0
            return .boolean(same == (op == "=="))
        case "<", "<=", ">", ">=":
            let order: Int
            if case .bytes(let l) = a, case .bytes(let r) = b {
                order = l == r ? 0 : (l.lexicographicallyPrecedes(r) ? -1 : 1)
            } else if a.typeName == "number", b.typeName == "number" {
                guard let comparison = LuaNumber.compare(a, b) else { return .boolean(false) }
                order = comparison
            } else {
                // Lua implements > and >= by exchanging the operands.
                let (a, b) = op == ">" || op == ">=" ? (b, a) : (a, b)
                let reason = a.typeName == b.typeName
                    ? "attempt to compare two \(a.typeName) values"
                    : "attempt to compare \(a.typeName) with \(b.typeName)"
                throw LuaError(.runtime, line, reason)
            }
            switch op {
            case "<": return .boolean(order < 0)
            case ">": return .boolean(order > 0)
            case "<=": return .boolean(order <= 0)
            default: return .boolean(order >= 0)
            }
        default: return try LuaNumber.binary(op, a, b, line: line, budget: budget)
        }
    }

    func block(_ id: Int, restore: Bool = true) throws -> Result {
        let saved = environment
        let block = code.blocks[id]
        try push(block.entryLine)
        defer {
            if restore { environment = saved }
            depth -= 1
        }
        for (statement, line) in block.statements {
            try budget.charge(line)
            switch try runStatement(statement, line) {
            case .next: continue
            case let result: return result
            }
        }
        return .next
    }

    func runStatement(_ stmt: LuaCode.Statement, _ line: Int) throws -> Result {
        switch stmt {
        case .local(let names, let initial):
            let values = try many(initial, line: line)
            for (i, name) in names.enumerated() {
                try declare(name, i < values.count ? values[i] : .none, at: line)
            }
        case let .recursive(name, prototype):
            let index = bindings.count
            try declare(name, .none, at: line)
            let function = try closure(prototype, at: line)
            bindings[index].value = function
        case let .assign(targets, expressions, storeLine):
            let destinations = try destinations(targets, line)
            let values = try many(expressions, line: line)
            for i in targets.indices.reversed() {
                try assign(destinations[i], i < values.count ? values[i] : .none, storeLine)
            }
        case .execute(let id): _ = try evaluate(id)
        case .run(let id): return try block(id)
        case let .branch(arms, other):
            for (test, id) in arms {
                if try one(test).isTrue { return try block(id) }
            }
            if let id = other { return try block(id) }
        case let .whileLoop(test, id):
            while try one(test).isTrue {
                switch try block(id) {
                case .next: continue
                case .stop: return .next
                case .finish(let output): return .finish(output)
                }
            }
        case let .repeatLoop(id, test):
            let scope = environment
            defer { environment = scope }
            while true {
                environment = scope
                switch try block(id, restore: false) {
                case .stop: return .next
                case .finish(let values): return .finish(values)
                case .next: if try one(test).isTrue { return .next }
                }
            }
        case let .numericFor(name, first, last, step, prepLine, id):
            let start = try one(first)
            let limit = try one(last)
            let delta = try step.map { try one($0) } ?? .integer(1)
            return try numericLoop(name, start, limit, delta, id, prepLine)
        case let .genericFor(names, expressions, callLine, id):
            let setup = try many(expressions, line: line)
            let iterator = setup.first ?? .none
            let state = setup.count > 1 ? setup[1] : .none
            var control = setup.count > 2 ? setup[2] : .none
            let outer = environment
            defer { environment = outer }
            while true {
                environment = outer
                try budget.charge(line, bytes: 160)
                let values = try invoke(iterator, [state, control], callLine)
                // Only nil stops the iterator. The hidden control value
                // is independent of assignments to the visible local.
                guard let first = values.first, first != .none else { break }
                control = first
                for (i, name) in names.enumerated() {
                    try declare(name, i < values.count ? values[i] : .none, at: line)
                }
                switch try block(id) {
                case .next: continue
                case .stop: return .next
                case .finish(let output): return .finish(output)
                }
            }
        case .stop: return .stop
        case .finish(let ids): return .finish(try many(ids, line: line))
        }
        return .next
    }

    func numericLoop(_ name: String, _ start: LuaValue, _ end: LuaValue, _ step: LuaValue,
                     _ blockID: Int, _ line: Int) throws -> Result {
        let outer = environment
        defer { environment = outer }
        func body(_ value: LuaValue) throws -> Result {
            environment = outer
            try declare(name, value, at: line)
            return try block(blockID)
        }
        try budget.charge(line, work: 1 + cost(start) + cost(end) + cost(step))
        if case .integer(var i) = start, case .integer(let step) = step {
            let last: Int64
            switch try LuaNumber.convert(end, line: line, budget: budget) {
            case .integer(let n):
                last = n
            case .float(let limit):
                // Lua 5.3 uses an integer counter when the initial value and
                // step are integers, even if the limit is fractional.
                if let n = Int64(exactly: limit.rounded(step < 0 ? .up : .down)) {
                    last = n
                } else if limit > 0 {
                    if step < 0 { return .next }
                    last = .max
                } else {
                    if step > 0 { return .next }
                    // FORPREP substitutes zero for a nonnegative step
                    // and a limit below Int64.min or NaN. FORLOOP uses
                    // the descending comparison when the step is zero.
                    if step == 0 { i = 0 }
                    last = .min
                }
            default:
                throw LuaError(.runtime, line, "'for' limit must be a number")
            }
            while step > 0 ? i <= last : i >= last {
                switch try body(.integer(i)) {
                case .stop: return .next
                case .finish(let values): return .finish(values)
                case .next: i &+= step
                }
            }
            return .next
        }
        guard let last = try LuaNumber.real(end, line: line, budget: budget) else {
            throw LuaError(.runtime, line, "'for' limit must be a number")
        }
        guard let step = try LuaNumber.real(step, line: line, budget: budget) else {
            throw LuaError(.runtime, line, "'for' step must be a number")
        }
        guard let first = try LuaNumber.real(start, line: line, budget: budget) else {
            throw LuaError(.runtime, line, "'for' initial value must be a number")
        }
        // FORPREP subtracts the step. FORLOOP adds it even before the
        // first iteration, so a floating-point initial value can round.
        var i = (first - step) + step
        while step > 0 ? i <= last : i >= last {
            switch try body(.float(i)) {
            case .stop: return .next
            case .finish(let values): return .finish(values)
            case .next: i += step
            }
        }
        return .next
    }
}
