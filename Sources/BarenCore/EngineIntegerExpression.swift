// e-TeX integer expressions. Keep arithmetic wide even on wasm32 so a*b/c
// can use its full product before the result is checked against TeX's range.
extension EngineJob {
    private func checkedExpression(_ value: Int64) throws -> Int64 {
        guard (-2_147_483_647...2_147_483_647).contains(value) else {
            throw fail("Integer expression arithmetic overflow")
        }
        return value
    }

    func roundedQuotient(_ numerator: Int64, by denominator: Int64) throws -> Int64 {
        guard denominator != 0 else { throw fail("Integer expression division by zero") }
        let magnitude = (abs(numerator) + abs(denominator) / 2) / abs(denominator)
        return ((numerator < 0) != (denominator < 0)) ? -magnitude : magnitude
    }

    func expressionToken(deferBranchAt depth: Int?) throws -> TeXToken? {
        while let token = try nextExpanded(deferBranchAt: depth) {
            if token.symbol.category != 10 { return token }
        }
        return nil
    }

    func expressionFactor(level: Int, deferBranchAt depth: Int?) throws -> Int64 {
        guard let first = try expressionToken(deferBranchAt: depth) else {
            throw fail("Expected integer expression operand")
        }
        guard first.symbol == .character("(", 12) else {
            try putBackExpanded(first)
            return Int64(try integer(deferBranchAt: depth))
        }
        guard level < 64 else { throw fail("Integer expression nesting limit exceeded") }
        let value = try expressionSum(level: level + 1, deferBranchAt: depth)
        guard try expressionToken(deferBranchAt: depth)?.symbol == .character(")", 12) else {
            throw fail("Expected closing parenthesis in integer expression")
        }
        return value
    }

    private func expressionTerm(level: Int, deferBranchAt depth: Int?) throws -> Int64 {
        var value = try expressionFactor(level: level, deferBranchAt: depth)
        while let op = try expressionToken(deferBranchAt: depth) {
            if op.symbol == .character("/", 12) {
                let divisor = try expressionFactor(level: level, deferBranchAt: depth)
                value = try checkedExpression(roundedQuotient(value, by: divisor))
            } else if op.symbol == .character("*", 12) {
                let factor = try expressionFactor(level: level, deferBranchAt: depth)
                let product = value * factor
                let next = try expressionToken(deferBranchAt: depth)
                if next?.symbol == .character("/", 12) {
                    let divisor = try expressionFactor(level: level, deferBranchAt: depth)
                    value = try checkedExpression(roundedQuotient(product, by: divisor))
                } else {
                    if let next { try push([next]) }
                    value = try checkedExpression(product)
                }
            } else {
                try push([op]); break
            }
        }
        return value
    }

    private func expressionSum(level: Int, deferBranchAt depth: Int?) throws -> Int64 {
        var value = try expressionTerm(level: level, deferBranchAt: depth)
        while let op = try expressionToken(deferBranchAt: depth) {
            let subtract = op.symbol == .character("-", 12)
            guard subtract || op.symbol == .character("+", 12) else {
                try push([op]); break
            }
            let term = try expressionTerm(level: level, deferBranchAt: depth)
            value = try checkedExpression(subtract ? value - term : value + term)
        }
        return value
    }

    func integerExpression(deferBranchAt depth: Int?) throws -> Int {
        let result = try expressionSum(level: 0, deferBranchAt: depth)
        if let terminator = try expressionToken(deferBranchAt: depth), primitiveName(terminator) != "relax", !actsAsRelaxAfterNoexpand(terminator) {
            try push([terminator])
        }
        return Int(result)
    }
}
