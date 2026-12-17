extension EngineJob {
    // Lower only this ordinary-execution sequence:
    // \expandafter\def\expandafter\target\expandafter{\target <tail>}
    // The old argument-free body is expanded once, then scanned unexpanded
    // into the new definition. Copy its already validated tokens directly;
    // the tail still goes through the ordinary balanced-group scanner.
    // Matching uses live primitive meanings and token identity, not a package
    // name. Expanded definitions and other scanners never call this method.
    func executeLiteralMacroAppend(_ token: TeXToken) throws -> Bool {
        guard nfssBodyAcquisition == nil, token.symbol == .control("expandafter"), isOriginalPrimitive(token),
              !token.protected, !token.frozenRelax,
              !globalNext, !longNext, !protectedNext, !outerNext,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              !isPackingRunningHead, !isPackingStandardOutputLayer,
              expansionDepth == 0, canPushInputFrame(reserving: 6),
              let frame = frames.last, frame.reader == nil,
              frame.cursor <= frame.tokenCount - 6 else { return false }

        let start = frame.cursor
        let definition = frame.token(at: start)
        let firstExpansion = frame.token(at: start + 1)
        let target = frame.token(at: start + 2)
        let secondExpansion = frame.token(at: start + 3)
        let opening = frame.token(at: start + 4)
        let previous = frame.token(at: start + 5)
        guard definition.symbol == .control("def"), isOriginalPrimitive(definition),
              firstExpansion.symbol == .control("expandafter"), isOriginalPrimitive(firstExpansion),
              secondExpansion.symbol == .control("expandafter"), isOriginalPrimitive(secondExpansion),
              opening.symbol.category == 1, previous.symbol == target.symbol,
              [definition, firstExpansion, target, secondExpansion, opening, previous]
                .allSatisfy({ !$0.protected && !$0.frozenRelax }),
              case .macro(let original)? = getMeaning(previous),
              original.prefix.isEmpty, original.delimiters.isEmpty,
              original.optionalFirst == nil, original.documentArguments == nil,
              !original.isOuter, original.body.count < 250_000 else { return false }

        try JobDeadline.check()
        if !original.literalAppendBodyIsSafe {
            var depth = 0
            for (index, value) in original.body.enumerated() {
                if index.isMultiple(of: 1024) { try JobDeadline.check() }
                if value.symbol.category == 6 || value.symbol == .loaderBoundary { return false }
                if value.symbol.category == 1 { depth += 1 }
                if value.symbol.category == 2 { depth -= 1 }
                guard depth >= 0 else { return false }
            }
            guard depth == 0 else { return false }
        }

        // Charge the fixed input which is actually consumed here. The existing
        // five-million token-input cap and eight-million dispatch ceiling are
        // unchanged; a bounded array copy does not dispatch the old body again.
        // The combined body keeps the original 250,000-token group limit.
        try spend(6)
        try JobDeadline.check()
        textGroupBoundary()
        frame.cursor += 6
        let body = try groupBody(startingWith: original.body.tokens(in: self), storing: true)
        try validateBody(body, parameters: 0)
        try JobDeadline.check()
        var result = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
        result.literalAppendBodyIsSafe = !body.contains { $0.symbol.category == 6 || $0.symbol == .loaderBoundary }
        assign(target.symbol, .macro(result), global: false)
        try finishAssignment()
        return true
    }
}
