// A dimension or glue expression has additive terms of its own type. Only
// integer factors follow "*" and "/"; parentheses inherit the operand type.
extension EngineJob {
    enum QuantityKind { case dimension, glue, muGlue }

    // A glue operand retains all three components when scanned as glue.
    // Dimension-valued primitives, by contrast, can be followed by plus/minus.
    func expressionGlueUnit(_ token: TeXToken) -> Bool? {
        switch primitiveName(token) {
        case "muexpr", "gluetomu": return true
        case "glueexpr", "mutoglue": return false
        case "lastskip": return !inWriteExpansion && inMathMode && mathLastSkip?.mu == true
        default: return nil
        }
    }

    func internalExpression(_ token: TeXToken, deferBranchAt depth: Int? = nil) throws -> TeXGlue? {
        let kind: QuantityKind
        switch primitiveName(token) {
        case "parshapeindent", "parshapelength", "parshapedimen":
            return try TeXGlue(widthSP: paragraphShapeDimension(primitiveName(token)!, deferBranchAt: depth))
        case "gluestretch", "glueshrink":
            let part = try inspectedGluePart(stretch: primitiveName(token) == "gluestretch", deferBranchAt: depth)
            return TeXGlue(widthSP: part.amountSP)
        case "fontcharwd": return try TeXGlue(widthSP: fontCharacterDimension(.width, deferBranchAt: depth))
        case "fontcharht": return try TeXGlue(widthSP: fontCharacterDimension(.height, deferBranchAt: depth))
        case "fontchardp": return try TeXGlue(widthSP: fontCharacterDimension(.depth, deferBranchAt: depth))
        case "fontcharic": return try TeXGlue(widthSP: fontCharacterDimension(.italic, deferBranchAt: depth))
        case "fontdimen": return try TeXGlue(widthSP: textFontDimension(deferBranchAt: depth))
        case "pagegoal", "pagetotal", "pageshrink", "pagestretch", "pagefilstretch", "pagefillstretch", "pagefilllstretch":
            return try TeXGlue(widthSP: readPageDimension(primitiveName(token)!))
        case "prevdepth":
            guard !inWriteExpansion else { throw fail("Previous depth is undefined during write expansion") }
            if scanningInternalVerticalList, let inner = verticalBoxLevels.last { return TeXGlue(widthSP: inner.previousDepth) }
            if isApplyingPageCounterActions, !inRestrictedHorizontalBox { return TeXGlue(widthSP: InterlineGap.ignoredDepth) }
            try advanceLayoutProbe()
            guard let depth = pageProbe?.currentPreviousDepth else { throw fail("Previous depth is defined only in vertical mode") }
            return TeXGlue(widthSP: depth)
        case "lastskip":
            if inWriteExpansion { return TeXGlue() }
            if inMathMode { return mathLastSkip?.value ?? TeXGlue() }
            if scanningInternalVerticalList, let inner = verticalBoxLevels.last {
                try requireAccessibleVerticalTail()
                return inner.lastSkip
            }
            if let glue = initialHorizontalGlue { return glue }
            if isApplyingPageCounterActions, !inRestrictedHorizontalBox { return TeXGlue() }
            try advanceLayoutProbe()
            if let tail = explicitOutputListTail { return tail.glue ?? TeXGlue() }
            return pageProbe?.currentLastSkip ?? TeXGlue()
        case "lastkern":
            if inWriteExpansion { return TeXGlue() }
            if inMathMode { return TeXGlue(widthSP: mathLastKernSP) }
            if scanningInternalVerticalList, let inner = verticalBoxLevels.last {
                try requireAccessibleVerticalTail()
                if case .kern(let amount)? = inner.nodes.last { return TeXGlue(widthSP: amount) }
                return TeXGlue()
            }
            if isApplyingPageCounterActions, !inRestrictedHorizontalBox { return TeXGlue() }
            try advanceLayoutProbe()
            if let tail = explicitOutputListTail { return TeXGlue(widthSP: tail.kern) }
            guard let value = try pageProbe?.currentLastKern() ?? standardOutputListTail?.standardKern else {
                throw fail("Lastkern in the outer vertical page builder is unsupported")
            }
            return TeXGlue(widthSP: value)
        case "dimexpr": kind = .dimension
        case "glueexpr", "mutoglue": kind = .glue
        case "muexpr", "gluetomu": kind = .muGlue
        default: return nil
        }
        guard quantityExpressionDepth < 64 else { throw fail("Quantity expression nesting limit exceeded") }
        quantityExpressionDepth += 1
        let previous = dimensionBranchDepth
        dimensionBranchDepth = depth ?? previous
        defer {
            dimensionBranchDepth = previous
            quantityExpressionDepth -= 1
        }
        // Conversions preserve the scaled integers and their stretch orders.
        // Only the unit used to read and report the value changes.
        if primitiveName(token) == "gluetomu" { return try readGlue() }
        if primitiveName(token) == "mutoglue" { return try readGlue(mu: true) }
        let value = try quantitySum(kind, level: 0)
        if let token = try expressionToken(deferBranchAt: dimensionBranchDepth),
           primitiveName(token) != "relax", !actsAsRelaxAfterNoexpand(token) { try push([token]) }
        return value
    }

    func inspectedGluePart(stretch: Bool, deferBranchAt depth: Int?) throws -> TeXGluePart {
        guard quantityExpressionDepth < 64 else { throw fail("Glue inspection nesting limit exceeded") }
        quantityExpressionDepth += 1
        let previous = dimensionBranchDepth
        dimensionBranchDepth = depth ?? previous
        defer {
            dimensionBranchDepth = previous
            quantityExpressionDepth -= 1
        }
        let value = try readGlue()
        return stretch ? value.stretch : value.shrink
    }

    private func quantityFactor(_ kind: QuantityKind, level: Int) throws -> TeXGlue {
        guard let token = try expressionToken(deferBranchAt: dimensionBranchDepth) else {
            throw fail("Expected quantity expression operand")
        }
        if token.symbol == .character("(",12) {
            guard level < 64 else { throw fail("Quantity expression nesting limit exceeded") }
            let nested = try quantitySum(kind, level:level + 1)
            guard try expressionToken(deferBranchAt: dimensionBranchDepth)?.symbol == .character(")",12) else {
                throw fail("Expected closing parenthesis in quantity expression")
            }
            return nested
        }
        try putBackExpanded(token)
        let value = kind == .dimension ? try TeXGlue(widthSP: readDimension()) : try readGlue(mu: kind == .muGlue)
        return try quantityMap(value) { $0 }
    }

    private func quantitySum(_ kind: QuantityKind, level: Int) throws -> TeXGlue {
        var value = try quantityTerm(kind, level:level)
        while let token = try expressionToken(deferBranchAt: dimensionBranchDepth) {
            let subtract = token.symbol == .character("-",12)
            guard subtract || token.symbol == .character("+",12) else { try push([token]); break }
            let term = try quantityTerm(kind, level:level)
            func sum(_ lhs: Int64, _ rhs: Int64) -> Int64 { subtract ? lhs - rhs : lhs + rhs }
            func combine(_ lhs: TeXGluePart, _ rhs: TeXGluePart) -> TeXGluePart {
                // In e-TeX a dominant higher order is selected verbatim even
                // for subtraction. Only components of the same order subtract.
                if rhs.amountSP == 0 { return lhs }
                if lhs.order != rhs.order { return lhs.order > rhs.order ? lhs : rhs }
                return TeXGluePart(amountSP: sum(lhs.amountSP, rhs.amountSP), order: lhs.order)
            }
            value = try quantityMap(TeXGlue(widthSP: sum(value.widthSP, term.widthSP),
                    stretch: combine(value.stretch, term.stretch), shrink: combine(value.shrink, term.shrink)), normalizeZero: true) { $0 }
        }
        return value
    }

    private func quantityTerm(_ kind: QuantityKind, level: Int) throws -> TeXGlue {
        var value = try quantityFactor(kind, level:level)
        var firstOperator = true
        while let token = try expressionToken(deferBranchAt: dimensionBranchDepth) {
            if firstOperator, token.symbol.category == 12, ["+","-","*","/"].contains(token.symbol.literal ?? "") {
                // e-TeX normalizes the initial glue operand on entry to an
                // operation. A scale may then leave a zero with its old order.
                value = try quantityMap(value, normalizeZero: true) { $0 }
                firstOperator = false
            }
            let multiply = token.symbol == .character("*",12)
            guard multiply || token.symbol == .character("/",12) else { try push([token]); break }
            let integer = try expressionFactor(level:level, deferBranchAt:dimensionBranchDepth)
            if multiply {
                let next = try expressionToken(deferBranchAt: dimensionBranchDepth)
                if next?.symbol == .character("/",12) {
                    let divisor = try expressionFactor(level:level, deferBranchAt:dimensionBranchDepth)
                    // Preserve the widened product until after division.
                    value = try quantityMap(value) { try roundedQuotient($0 * integer, by:divisor) }
                } else {
                    if let next { try push([next]) }
                    value = try quantityMap(value) { $0 * integer }
                }
            } else {
                value = try quantityMap(value) { try roundedQuotient($0, by:integer) }
            }
        }
        return value
    }

    private func quantityMap(_ value: TeXGlue, normalizeZero: Bool = false, _ transform: (Int64) throws -> Int64) throws -> TeXGlue {
        func component(_ n: Int64) throws -> Int64 {
            let result = try transform(n)
            guard (-1_073_741_823...1_073_741_823).contains(result) else {
                throw fail("Quantity expression arithmetic overflow")
            }
            return result
        }
        func gluePart(_ part: TeXGluePart) throws -> TeXGluePart {
            let n = try component(part.amountSP)
            return TeXGluePart(amountSP: n, order: normalizeZero && n == 0 ? 0 : part.order)
        }
        return try TeXGlue(widthSP:component(value.widthSP),stretch:gluePart(value.stretch),shrink:gluePart(value.shrink))
    }
}
