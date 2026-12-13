extension EngineJob {
    // Execute only the live macro shape
    //   \storedtoks{#1}\edef#3{\the\storedtoks}
    // after its ordinary argument scanners have finished. PGF's final space
    // helper uses this shape; its preceding trimming/path helpers still run.
    // Expansion-only calls retain the original replacement stream.
    func executeTokenListDefinition(_ token: TeXToken, macro: TeXMacro) throws -> Bool {
        guard !token.protected, !token.frozenRelax, !token.alignmentEnd,
              !globalNext, !longNext, !protectedNext, !outerNext,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              !isPackingRunningHead, !isPackingStandardOutputLayer,
              expansionDepth < 62, frames.count < 506,
              macro.prefix.isEmpty, macro.delimiters.count == 3,
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter, !macro.isProtected, macro.body.count == 12 else { return false }

        let body = try macro.body.tokens(in: self)
        let symbols: [TeXSymbol] = [body[0].symbol, .character("{", 1),
            .character("#", 6), .character("1", 12), .character("}", 2),
            .control("edef"), .character("#", 6), .character("3", 12),
            .character("{", 1), .control("the"), body[0].symbol, .character("}", 2)]
        guard zip(body, symbols).allSatisfy({ actual, expected in
                  actual.symbol == expected && !actual.protected && !actual.frozenRelax && !actual.alignmentEnd
              }),
              isOriginalPrimitive(body[5]), isOriginalPrimitive(body[9]),
              case .tokenRegister(let register)? = getMeaning(body[0]), register >= 0 else { return false }

        let arguments: [[TeXToken]]
        do {
            restrictedScanDepth += 1
            defer { restrictedScanDepth -= 1 }
            arguments = try macro.delimiters.map { delimiter in
                try delimiter.isEmpty ? argument(allowParagraph: macro.isLong)
                    : delimitedArgument(delimiter, allowParagraph: macro.isLong)
            }
        }
        func interpretOriginalBody() throws -> Bool {
            try installMacroReplacement(body, arguments: arguments)
            return true
        }

        let value = arguments[0]
        // Keep the normal macro-invocation bound at both parameter insertion
        // points. Invalid/multiple targets retain the ordinary diagnostics and
        // any register assignment that precedes those diagnostics.
        guard arguments[2].count == 1, let target = arguments[2].first,
              target.symbol.name != nil || { if case .active = target.symbol { return true }; return false }(),
              !target.protected, !target.frozenRelax, !target.alignmentEnd,
              value.count <= 249_995 else { return try interpretOriginalBody() }

        try JobDeadline.check()
        var encoded: [TeXToken] = []
        encoded.reserveCapacity(value.count)
        for (index, item) in value.enumerated() {
            if index.isMultiple(of: 1024) { try JobDeadline.check() }
            // \the quotes literal parameter characters in an edef, including
            // a marker followed by a digit. All token metadata stays intact.
            if item.symbol.category == 6 { encoded.append(item) }
            encoded.append(item)
            guard encoded.count <= 250_000 else { return try interpretOriginalBody() }
        }
        // This materialization is still charged to the cumulative token cap.
        // The old macro replacement and the subsequent balanced-group replay
        // are absent: no generated payload is dispatched a second time.
        allocated += encoded.count
        guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded") }
        try spend(2)
        try JobDeadline.check()
        textGroupBoundary()
        storeTokenList(register, value, global: false)
        textGroupBoundary()
        // All markers were doubled above, so there is no remaining argument
        // number to validate. As in a regular edef, both BranchLiteralIndex
        // and MacroGroupIndex bound their metadata to 8192 tokens. Larger
        // definitions cannot benefit from another pass over this array.
        var macro = TeXMacro(prefix: [], delimiters: [], body: encoded, optionalFirst: nil)
        if encoded.count <= 8192 { try macro.validateDefinition(in: self) }
        assign(target.symbol, .macro(macro), global: false)
        point = body[11].point
        return true
    }
}
