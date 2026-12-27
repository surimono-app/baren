/// Operands refer to indexes in the current chunk. Keeping the nodes in
/// flat storage also bounds destruction of deeply nested rejected chunks.
struct LuaCode {
    typealias Expr = Int
    typealias Block = Int

    struct Prototype {
        let parameters: [String]
        let variadic: Bool
        let body: Block
    }

    enum Operation {
        case literal(LuaValue)
        case variable(String)
        case spread
        case single(Expr)
        // A short circuit known to select its right operand still
        // evaluates the left operand, including any side effects.
        case selected(Expr, Expr)
        case unary(String, Expr)
        case binary(String, Expr, Expr)
        case index(Expr, Expr)
        case construct([(key: Expr?, value: Expr, line: Int)])
        case function(Prototype)
        case call(Expr, method: (name: [UInt8], line: Int)?, [Expr])
    }

    enum Statement {
        case local([String], [Expr])
        case recursive(String, Prototype)
        case assign([Expr], [Expr], storeLine: Int)
        case execute(Expr)
        case run(Block)
        case branch([(Expr, Block)], Block?)
        case whileLoop(Expr, Block)
        case repeatLoop(Block, Expr)
        case numericFor(String, Expr, Expr, Expr?, prepLine: Int, Block)
        case genericFor([String], [Expr], callLine: Int, Block)
        case stop
        case finish([Expr])
    }

    var expressions: [(op: Operation, line: Int)] = []
    var blocks: [(statements: [(stmt: Statement, line: Int)], entryLine: Int)] = []
    var entry = 0
}

// Each reference to an outer local creates an upvalue in every intervening
// function. A reference to a free name captures the visible _ENV instead.
// This tracks the compiler's limits even in branches that will never run.
private struct LuaScope {
    private var owners: [String: Int] = [:]
    private var locals: [(name: String?, previous: Int?)] = []
    private var functions: [(base: Int, captures: Set<String>)] = []

    var count: Int { locals.count }
    var active: Int { count - (functions.last?.base ?? 0) }

    func isLocal(_ name: String) -> Bool {
        owners[name] == functions.count
    }

    func isGlobal(_ name: String) -> Bool {
        owners[name] == nil && name != "_ENV"
    }

    mutating func enterFunction() {
        functions.append((count, []))
    }

    mutating func leaveFunction() {
        restore(functions.removeLast().base)
    }

    mutating func declare(_ name: String? = nil) {
        let owner = functions.count
        let previous = name.flatMap { owners.updateValue(owner, forKey: $0) }
        locals.append((name, previous))
    }

    mutating func restore(_ level: Int) {
        while locals.count > level {
            let (name, previous) = locals.removeLast()
            if let name { owners[name] = previous }
        }
    }

    mutating func reference(_ name: String, line: Int, budget: LuaBudget) throws {
        let key = owners[name] == nil ? "_ENV" : name
        let owner = owners[key] ?? 0
        for i in (owner..<functions.count).reversed() {
            if functions[i].captures.contains(key) { break }
            guard functions[i].captures.count < 255 else {
                throw LuaError(.syntax, line, "too many upvalues (limit is 255)")
            }
            try budget.charge(line, work: 1 + key.utf8.count, bytes: 80)
            functions[i].captures.insert(key)
        }
    }
}

final class LuaParser {
    private var lexer: LuaLexer
    private var current: LuaToken
    private var lookahead: LuaToken?
    private var lastLine = 1
    private let budget: LuaBudget
    private var code = LuaCode()
    // Parser-only facts, indexed like expressions. Keep the arithmetic
    // nodes for execution, including their work and stack accounting.
    private enum TestOperand {
        case literal(Bool), comparison, negated, register, load

        // A branch can invert a comparison or cancel an OP_NOT.
        // A second 'not' needs the first result in a register.
        func needsSlot(for op: String) -> Bool {
            switch self {
            case .literal(let truth): return op != "not" && truth != (op == "and")
            case .comparison, .register: return false
            case .negated: return op == "not"
            case .load: return true
            }
        }

        var inverted: TestOperand {
            switch self {
            case .literal(let truth): return .literal(!truth)
            case .comparison: return .comparison
            default: return .negated
            }
        }
    }

    private var facts: [(value: LuaValue?, truth: Bool?, operand: TestOperand)] = []
    private var nesting = 0
    private var inLoop = false
    private var unmatchedBreak: Int?
    private var scope = LuaScope()
    private var pendingSlots = 0
    private var variadic = true

    private init(source: [UInt8], budget: LuaBudget) throws {
        var lexer = try LuaLexer(source: source, budget: budget)
        self.current = try lexer.next()
        self.lexer = lexer
        self.budget = budget
    }

    static func parse(_ source: [UInt8], budget: LuaBudget) throws -> LuaCode {
        try budget.charge(1)
        let reader = try LuaParser(source: source, budget: budget)
        let body = try reader.block()
        guard reader.current.kind == .eof else {
            throw LuaError(.syntax, reader.current.line, "<eof> expected near " + reader.near)
        }
        try reader.finishFunction()
        reader.code.entry = body
        return reader.code
    }

    // Table field disambiguation can move the lexer to another line
    // before we consume the identifier.
    private var lexerLine: Int { lookahead?.line ?? current.line }

    private func advance() throws {
        lastLine = lexerLine
        if let buffered = lookahead {
            current = buffered
            lookahead = nil
        } else {
            current = try lexer.next()
        }
    }

    private func following() throws -> LuaToken.Kind {
        if let lookahead { return lookahead.kind }
        let token = try lexer.next()
        lookahead = token
        return token.kind
    }

    private func symbol(_ text: String) -> Bool { current.kind == .symbol(text) }

    private func consume(_ text: String) throws -> Bool {
        guard symbol(text) else { return false }
        try advance()
        return true
    }

    private func require(_ text: String) throws {
        guard try consume(text) else { throw LuaError(.syntax, current.line, "'\(text)' expected") }
    }

    private var near: String {
        let near: String
        switch current.kind {
        case .symbol(let s), .name(let s): near = "'\(s)'"
        case .literal: near = "literal"
        case .eof: near = "<eof>"
        }
        return near
    }

    private func unexpected() -> LuaError {
        LuaError(.syntax, current.line, "unexpected symbol near \(near)")
    }

    // A break that cannot reach a loop is diagnosed when the function
    // closes, after any earlier syntax failure in the rest of its body.
    private func finishFunction() throws {
        if let line = unmatchedBreak {
            throw LuaError(.syntax, current.line, "<break> at line \(line) not inside a loop")
        }
    }

    private func enter() throws {
        try budget.charge(current.line)
        guard nesting < 48 else { throw LuaError(.limit, current.line, "Lua syntax too deeply nested") }
        nesting += 1
    }

    private func name() throws -> String {
        guard case .name(let s) = current.kind else {
            throw LuaError(.syntax, current.line, "<name> expected")
        }
        try budget.charge(current.line, work: s.utf8.count)
        try advance()
        return s
    }

    private func variable(_ line: Int) throws -> Int {
        let identifier = try name()
        try scope.reference(identifier, line: current.line, budget: budget)
        return add(.variable(identifier), line)
    }

    private func add(_ op: LuaCode.Operation, _ line: Int, constant: LuaValue? = nil) -> Int {
        let id = code.expressions.count
        switch op {
        case .literal(let value): facts.append((value, value.isTrue, .literal(value.isTrue)))
        case .single(let inner), .selected(_, let inner):
            facts.append(facts[inner])
        // A known outcome can still have pending branches. Negation
        // swaps those branches without making the value a constant.
        case .unary("not", let item):
            facts.append((constant, facts[item].truth.map { !$0 }, facts[item].operand.inverted))
        case .binary(let test, _, let right) where test == "and" || test == "or":
            let known = facts[right].truth == (test == "or") ? facts[right].truth : nil
            facts.append((nil, known, facts[right].operand))
        case .binary(let test, _, _) where Self.priority[test] == 3:
            facts.append((nil, nil, .comparison))
        case .variable(let name) where scope.isLocal(name):
            facts.append((nil, nil, .register))
        case .call, .construct, .function:
            facts.append((nil, nil, .register))
        default:
            let truth = constant?.isTrue
            facts.append((constant, truth, truth.map(TestOperand.literal) ?? .load))
        }
        code.expressions.append((op, line))
        return id
    }

    private var atEnd: Bool {
        switch current.kind {
        case .eof, .symbol("end"), .symbol("else"), .symbol("elseif"), .symbol("until"): return true
        default: return false
        }
    }

    private func checkLocals(_ count: Int) throws {
        guard count <= 200 - scope.active else {
            throw LuaError(.syntax, current.line, "too many local variables (limit is 200)")
        }
    }

    // The reference compiler requires fewer than 255 registers. Count
    // the slots that must stay occupied across a list or nested call.
    // Dynamic expansion of the last result has its own runtime limit.
    private func checkSlots(_ count: Int) throws {
        guard scope.active + pendingSlots + count < 255 else {
            throw LuaError(.syntax, current.line, "function or expression needs too many registers")
        }
    }

    private func reserve(_ count: Int) throws {
        try checkSlots(count)
        pendingSlots += count
    }

    private func block(loop: Bool = false, keepLocals: Bool = false) throws -> Int {
        try enter()
        let outer = inLoop
        let saved = scope.count
        inLoop = loop || inLoop
        defer {
            if !keepLocals { scope.restore(saved) }
            inLoop = outer
            nesting -= 1
        }
        var statements: [(LuaCode.Statement, Int)] = []
        while !atEnd {
            let line = current.line
            try budget.charge(line)
            if try consume(";") { continue }
            if try consume("return") {
                let results = atEnd || symbol(";") ? [] : try expressionList()
                _ = try consume(";")
                statements.append((.finish(results), line))
                break
            }
            statements.append((try statement(), line))
        }
        let result = code.blocks.count
        // An empty block has no first statement. Use its closing token
        // (or the end of the chunk) when charging for block entry.
        code.blocks.append((statements, statements.first?.1 ?? current.line))
        return result
    }

    private func statement() throws -> LuaCode.Statement {
        let line = current.line
        if symbol("goto") || symbol("::") {
            throw LuaError(.unsupported, line, "Lua goto and labels are unsupported")
        }
        if try consume("local") {
            if try consume("function") {
                let localName = try name()
                try checkLocals(1)
                scope.declare(localName)
                return .recursive(localName, try prototype())
            }
            var names = [String]()
            repeat {
                names.append(try name())
                try checkLocals(names.count)
            } while try consume(",")
            let initial = try consume("=") ? try expressionList() : []
            for name in names { scope.declare(name) }
            return .local(names, initial)
        }
        if try consume("function") {
            var destination = try variable(line)
            while try consume(".") { destination = try member(of: destination) }
            let method = try consume(":")
            if method { destination = try member(of: destination) }
            let function = try prototype(method: method)
            return .assign([destination], [add(.function(function), line)], storeLine: line)
        }
        if try consume("break") {
            if !inLoop && unmatchedBreak == nil { unmatchedBreak = line }
            return .stop
        }
        if try consume("do") {
            let body = try block()
            try require("end")
            return .run(body)
        }
        if try consume("if") {
            var arms: [(Int, Int)] = []
            repeat {
                let condition = try expression()
                try require("then")
                recordLoad(condition)
                arms.append((condition, try block()))
            } while try consume("elseif")
            let other = try consume("else") ? try block() : nil
            try require("end")
            return .branch(arms, other)
        }
        if try consume("while") {
            let condition = try expression()
            try require("do")
            let body = try block(loop: true)
            try require("end")
            return .whileLoop(condition, body)
        }
        if try consume("repeat") {
            // The condition is still in the loop body's lexical scope.
            let saved = scope.count
            defer { scope.restore(saved) }
            let body = try block(loop: true, keepLocals: true)
            try require("until")
            return .repeatLoop(body, try expression())
        }
        if try consume("for") {
            let index = try name()
            // Three internal control values, then the visible names.
            let saved = scope.count
            defer { scope.restore(saved) }
            try checkLocals(4)
            if try !consume("=") {
                var names = [index]
                while try consume(",") {
                    names.append(try name())
                    try checkLocals(3 + names.count)
                }
                try require("in")
                let callLine = current.line
                let items = try expressionList()
                try require("do")
                for _ in 0..<3 { scope.declare() }
                for name in names { scope.declare(name) }
                let body = try block(loop: true)
                try require("end")
                return .genericFor(names, items, callLine: callLine, body)
            }
            let start = try expression()
            try require(",")
            scope.declare()
            let last = try expression()
            scope.declare()
            let step = try consume(",") ? try expression() : nil
            try require("do")
            let prepLine = lastLine
            scope.declare()
            scope.declare(index)
            let body = try block(loop: true)
            try require("end")
            return .numericFor(index, start, last, step, prepLine: prepLine, body)
        }
        let left = try prefix()
        if !symbol("=") && !symbol(",") {
            guard case .call = code.expressions[left].op else {
                throw LuaError(.syntax, current.line, "syntax error near " + near)
            }
            return .execute(left)
        }
        var targets = [Int]()
        var target = left
        while true {
            switch code.expressions[target].op {
            case .variable, .index: targets.append(target)
            default: throw LuaError(.syntax, current.line, "syntax error near \(near)")
            }
            if try !consume(",") { break }
            target = try prefix()
            // The reference parser descends one C level per extra target.
            // The surrounding blocks and expressions already occupy levels.
            guard targets.count + nesting < 200 else {
                throw LuaError(.syntax, current.line, "too many C levels (limit is 200)")
            }
        }
        try require("=")
        let values = try expressionList(targets: targets)
        return .assign(targets, values, storeLine: lastLine)
    }

    private func prototype(method: Bool = false) throws -> LuaCode.Prototype {
        try require("(")
        var parameters: [String] = []
        let saved = (inLoop, variadic, unmatchedBreak, pendingSlots)
        scope.enterFunction()
        defer {
            scope.leaveFunction()
            (inLoop, variadic, unmatchedBreak, pendingSlots) = saved
        }
        pendingSlots = 0
        unmatchedBreak = nil
        inLoop = false
        variadic = false
        if method {
            parameters.append("self")
            scope.declare("self")
        }
        if !symbol(")") {
            repeat {
                if try consume("...") { variadic = true; break }
                let parameter = try name()
                try checkLocals(1)
                parameters.append(parameter)
                scope.declare(parameter)
            } while try consume(",")
        }
        try require(")")
        let body = try block()
        try require("end")
        try finishFunction()
        return LuaCode.Prototype(parameters: parameters, variadic: variadic, body: body)
    }

    // When the list lengths match, the compiler stores the last value
    // directly. A local destination supplies its own register. A table
    // store can also use a constant, and a local source is already live.
    private func directStore(_ target: Int, value: Int) -> Bool {
        if case .variable(let name) = code.expressions[target].op {
            if scope.isLocal(name) { return true }
            if scope.isGlobal(name), facts[value].value != nil { return true }
        } else if facts[value].value != nil { return true }
        return isLocalValue(value)
    }

    private func isLocalValue(_ value: Int) -> Bool {
        var id = value
        while true {
            switch code.expressions[id].op {
            case .single(let child), .selected(_, let child): id = child
            case .variable(let name): return scope.isLocal(name)
            default: return false
            }
        }
    }

    private func expressionList(inCall: Bool = false, targets: [Int] = []) throws -> [Int] {
        let saved = pendingSlots
        defer { pendingSlots = saved }
        var list = [Int]()
        while true {
            let item = try expression()
            list.append(item)
            if try consume(",") {
                recordLoad(item)
                try reserve(1)
                continue
            }
            if inCall {
                // An open vararg reserves its result before the closing
                // delimiter. A fixed argument is moved after it.
                if case .spread = code.expressions[item].op { try checkSlots(1) }
                try require(")")
                recordLoad(item)
            }
            if targets.count == list.count, let last = targets.last, directStore(last, value: item) {
                return list
            }
            // Missing results are filled with nil, or supplied by the
            // final call or vararg. In either case they occupy slots.
            try reserve(1 + max(0, targets.count - list.count))
            return list
        }
    }

    // In Lua 5.3 a table access (including an environment lookup) can
    // stay pending until the compiler actually needs its value. The token
    // that forces the read supplies the line for an indexing error.
    private func recordLoad(_ id: Int) {
        switch code.expressions[id].op {
        case .variable, .index: code.expressions[id].line = lastLine
        default: break
        }
    }

    private func unaryConstant(_ op: String, _ item: Int, _ line: Int) throws -> LuaValue? {
        guard let value = facts[item].value else { return nil }
        switch op {
        case "not": return .boolean(!value.isTrue)
        case "-": return try LuaNumber.folded("-", .integer(0), value, line: line, budget: budget)
        case "~": return try LuaNumber.folded("~", value, .integer(-1), line: line, budget: budget)
        default: return nil
        }
    }

    private func concatenationLine(_ id: Int, fallback: Int) -> Int {
        var index = id
        while true {
            let (op, line) = code.expressions[index]
            switch op {
            case .single(let inner), .selected(_, let inner): index = inner
            case .binary("..", _, _): return line
            default: return fallback
            }
        }
    }

    private static let priority = [
        "or": 1, "and": 2,
        "<": 3, ">": 3, "<=": 3, ">=": 3, "~=": 3, "==": 3,
        "|": 4, "~": 5, "&": 6, "<<": 7, ">>": 7, "..": 8,
        "+": 9, "-": 9, "*": 10, "/": 10, "//": 10, "%": 10, "^": 12,
    ]

    private func expression(_ limit: Int = 0) throws -> Int {
        try enter()
        defer { nesting -= 1 }
        let token = current
        var result: Int
        switch token.kind {
        case .symbol(let op) where ["-", "not", "~", "#"].contains(op):
            try advance()
            let item = try expression(11)
            let constant = try unaryConstant(op, item, token.line)
            if op == "not" {
                if facts[item].operand.needsSlot(for: op) { try checkSlots(1) }
            } else if constant == nil && !isLocalValue(item) {
                // Unlike binary arithmetic, unary instructions need an
                // operand in a register even when it is a literal.
                try checkSlots(1)
            }
            result = add(.unary(op, item), token.line, constant: constant)
        case .literal(let v):
            try advance()
            result = add(.literal(v), token.line)
        case .symbol("true"), .symbol("false"), .symbol("nil"):
            let v: LuaValue = symbol("nil") ? .none : .boolean(symbol("true"))
            try advance()
            result = add(.literal(v), token.line)
        case .symbol("..."):
            guard variadic else { throw LuaError(.syntax, token.line, "cannot use '...' outside a vararg function") }
            try advance()
            result = add(.spread, token.line)
        case .symbol("function"):
            try advance()
            let function = try prototype()
            // Lua allocates the closure before the surrounding expression
            // can use it, even for a store back into a local variable.
            try checkSlots(1)
            result = add(.function(function), token.line)
        case .symbol("{"): result = try table()
        default: result = try prefix()
        }
        while case .symbol(let op) = current.kind, let power = Self.priority[op], power > limit {
            let line = current.line
            try advance()
            recordLoad(result)
            // Keep the left operand live while parsing the right. For
            // arithmetic and comparisons, locals and immediate constants
            // need no temporary. Concatenation uses consecutive registers.
            let saved = pendingSlots
            defer { pendingSlots = saved }
            if op == "and" || op == "or" {
                if facts[result].operand.needsSlot(for: op) { try checkSlots(1) }
            } else if op == ".." || (facts[result].value == nil && !isLocalValue(result)) {
                try reserve(1)
            }
            let right = try expression((op == "^" || op == "..") ? power - 1 : power)
            if power >= 3, op == ".." || (facts[right].value == nil && !isLocalValue(right)) {
                try checkSlots(1)
            }
            // If there is no jump, a local on the right can still be
            // read from its own register after a later call mutates it.
            // Like parentheses, the operator still limits it to one result.
            if (op == "and" || op == "or"), facts[result].truth == (op == "and") {
                result = add(.selected(result, right), line)
                continue
            }
            // Comparisons use the last consumed token. A chain of
            // concatenations uses the last merged instruction's line.
            let instructionLine: Int
            if power == 3 {
                instructionLine = lastLine
            } else if op == ".." {
                instructionLine = concatenationLine(right, fallback: line)
            } else {
                instructionLine = line
            }
            let constant: LuaValue?
            if let a = facts[result].value, let b = facts[right].value {
                constant = try LuaNumber.folded(op, a, b, line: line, budget: budget)
            } else {
                constant = nil
            }
            result = add(.binary(op, result, right), instructionLine, constant: constant)
        }
        return result
    }

    private func member(of target: Int) throws -> Int {
        let line = current.line
        let field = add(.literal(.bytes(Array(try name().utf8))), line)
        return add(.index(target, field), line)
    }

    private func prefix() throws -> Int {
        let start = lexerLine
        var result: Int
        if try consume("(") {
            let inner = try expression()
            try require(")")
            recordLoad(inner)
            result = add(.single(inner), start)
        } else if case .name = current.kind {
            result = try variable(start)
        } else { throw unexpected() }
        while true {
            try budget.charge(current.line)
            if try consume("[") {
                let key = try expression()
                try require("]")
                result = add(.index(result, key), lastLine)
            } else if try consume(".") {
                result = try member(of: result)
            } else {
                let method: (name: [UInt8], line: Int)?
                if try consume(":") {
                    let field = Array(try name().utf8)
                    recordLoad(result)
                    method = (field, lastLine)
                } else {
                    method = nil
                }
                guard let arguments = try arguments(method: method != nil) else { return result }
                result = add(.call(result, method: method, arguments), start)
            }
        }
    }

    private func arguments(method: Bool) throws -> [Int]? {
        let saved = pendingSlots
        defer { pendingSlots = saved }
        // The function and an implicit receiver precede explicit arguments.
        switch current.kind {
        case .symbol("("):
            try reserve(method ? 2 : 1)
            try advance()
            return try consume(")") ? [] : try expressionList(inCall: true)
        case .symbol("{"):
            try reserve(method ? 2 : 1)
            return [try table()]
        case .literal(.bytes(let bytes)):
            try reserve(method ? 2 : 1)
            let line = current.line
            try advance()
            // The literal is moved to an argument slot after the lexer
            // has read the next token, like a fixed argument in parentheses.
            try checkSlots(1)
            return [add(.literal(.bytes(bytes)), line)]
        default:
            if method { throw LuaError(.syntax, current.line, "function arguments expected near \(near)") }
            return nil
        }
    }

    private func table() throws -> Int {
        let saved = pendingSlots
        defer { pendingSlots = saved }
        let line = current.line
        // The constructor needs its own slot before the first field
        // is scanned, even in a call with no argument parentheses.
        try reserve(1)
        try require("{")
        var pendingFields = 0
        var fields: [(key: Int?, value: Int, line: Int)] = []
        while !symbol("}") {
            let key: Int?
            if try consume("[") {
                key = try expression()
                try require("]")
                try require("=")
            } else if case .name = current.kind, try following() == .symbol("=") {
                key = add(.literal(.bytes(Array(try name().utf8))), current.line)
                try require("=")
            } else {
                key = nil
            }
            let value = try expression()
            fields.append((key, value, lastLine))
            let separator = try consume(",") || consume(";")
            guard separator && !symbol("}") else { break }
            if key == nil {
                recordLoad(value)
                try reserve(1)
                pendingFields += 1
                if pendingFields == 50 {
                    pendingSlots -= pendingFields
                    pendingFields = 0
                }
            }
        }
        try require("}")
        if let last = fields.last, last.key == nil {
            recordLoad(last.value)
            try reserve(1)
        }
        return add(.construct(fields), line)
    }
}
