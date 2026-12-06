// l3prg Boolean expressions expand all operands. AND binds more tightly
// than OR. Parentheses and prefix negation may nest.
extension EngineJob {
    func explBoolean() throws -> Bool {
        let tokens = try expandList(argument()).filter { $0.symbol.category != 10 }
        var position = 0

        func consume(_ character: String) -> Bool {
            guard position < tokens.count, tokens[position].symbol.literal == character else { return false }
            position += 1
            return true
        }
        func operand(depth: Int) throws -> Bool {
            var negated = false
            while consume("!") { negated.toggle() }
            let value: Bool
            if consume("(") {
                guard depth < 128 else { throw fail("Boolean expression nesting limit exceeded") }
                value = try expression(depth: depth + 1)
                guard consume(")") else { throw fail("Missing closing parenthesis in Boolean expression") }
            } else if consume("1") { value = true }
            else if consume("0") { value = false }
            else {
                guard position < tokens.count else { throw fail("Missing Boolean operand") }
                let token = tokens[position]
                position += 1
                switch getMeaning(token) {
                case .characterConstant(let n)? where n == 0 || n == 1: value = n != 0
                case .countRegister(let index)? where (0...1).contains(state.counts[index] ?? 0):
                    value = (state.counts[index] ?? 0) != 0
                default: throw fail("Expected a Boolean predicate: " + token.symbol.notation)
                }
            }
            return value != negated
        }
        func conjunction(depth: Int) throws -> Bool {
            var result = try operand(depth: depth)
            while consume("&") {
                guard consume("&") else { throw fail("Expected && in Boolean expression") }
                let next = try operand(depth: depth)
                result = result && next
            }
            return result
        }
        func expression(depth: Int) throws -> Bool {
            var result = try conjunction(depth: depth)
            while consume("|") {
                guard consume("|") else { throw fail("Expected || in Boolean expression") }
                let next = try conjunction(depth: depth)
                result = result || next
            }
            return result
        }
        let result = try expression(depth: 0)
        guard position == tokens.count else { throw fail("Unexpected token in Boolean expression: " + tokens[position].symbol.notation) }
        return result
    }
}

extension EngineJob {
    /// l3skip's chained comparison reads each dimension as an e-TeX expression.
    /// A false comparison discards the remaining tokens without expanding them.
    func explDimensionComparison() throws -> Bool {
        let tokens = try argument()
        return try scanArgument(tokens) {
            func amount() throws -> Int64 {
                guard let value = try internalExpression(controlToken("dimexpr")) else {
                    throw fail("Expected dimension expression")
                }
                return value.widthSP
            }
            var left = try amount()
            var compared = false
            while let relation = try expressionToken(deferBranchAt: nil) {
                guard let first = relation.symbol.literal, ["<", ">", "!", "="].contains(first) else {
                    throw fail("Expected a dimension comparison operator")
                }
                var op = first
                guard let next = try expressionToken(deferBranchAt: nil) else {
                    throw fail("Missing right-hand dimension")
                }
                if next.symbol.literal == "=" { op += "=" } else { try push([next]) }
                let right = try amount()
                let result: Bool
                switch op {
                case "<": result = left < right
                case ">": result = left > right
                case "=", "==": result = left == right
                case "!=": result = left != right
                case "<=": result = left <= right
                case ">=": result = left >= right
                default: throw fail("Unsupported dimension comparison operator " + op)
                }
                if !result {
                    frames.removeAll()  // Only the isolated comparison argument.
                    return false
                }
                left = right
                compared = true
            }
            guard compared else { throw fail("Dimension comparison requires a relation") }
            return true
        }
    }
}
