extension EngineJob {
    // A live macro may start by storing one of its already-scanned arguments:
    //   \storedtoks{#n}<continuation>
    // Retain that argument array instead of materializing and rescanning it.
    // The continuation is still expanded and executed in the ordinary stream.
    func executeTokenRegisterAssignment(_ token: TeXToken, macro: TeXMacro) throws -> Bool {
        guard token.symbol != .control("["),
              !token.protected, !token.frozenRelax, !token.alignmentEnd,
              !globalNext, !longNext, !protectedNext, !outerNext,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              !isPackingRunningHead, !isPackingStandardOutputLayer,
              expansionDepth < 62, frames.count < 506,
              macro.prefix.isEmpty, (1...9).contains(macro.delimiters.count),
              macro.optionalFirst == nil, macro.documentArguments == nil,
              !macro.isOuter, !macro.isProtected, macro.body.count >= 5 else { return false }

        let body = try macro.body.tokens(in: self)
        guard case .tokenRegister(let register)? = getMeaning(body[0]), register >= 0,
              body[1].symbol.category == 1, body[2].symbol.category == 6,
              case .character(let digit, 12) = body[3].symbol,
              (49...57).contains(digit.value), Int(digit.value) - 48 <= macro.delimiters.count,
              body[4].symbol.category == 2,
              body.prefix(5).allSatisfy({ !$0.protected && !$0.frozenRelax && !$0.alignmentEnd }) else { return false }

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

        // Reading across a completed document hook can change live meanings.
        // The ordinary replacement resolves the target only after that read.
        guard case .tokenRegister(let currentRegister)? = getMeaning(body[0]),
              currentRegister == register else { return try interpretOriginalBody() }

        let value = arguments[Int(digit.value) - 49]
        guard value.count < 250_000 else { return try interpretOriginalBody() }
        // Preserve the original invocation bound before the first assignment.
        // Prefix removal must not turn an oversized later argument insertion
        // into an accepted replacement, or assign before the original error.
        try JobDeadline.check()
        var count = 0, index = 0
        while index < body.count {
            if index.isMultiple(of: 1024) { try JobDeadline.check() }
            let item = body[index]
            index += 1
            if item.symbol.category == 6 {
                guard index < body.count else { return try interpretOriginalBody() }
                let parameter = body[index]
                index += 1
                if parameter.symbol.category == 6 { count += 1 }
                else {
                    guard let literal = parameter.symbol.literal, let n = Int(literal),
                          n > 0, n <= arguments.count else { return try interpretOriginalBody() }
                    count += arguments[n - 1].count
                }
            } else { count += 1 }
            // The original path checks at parameter insertion points. A long
            // literal suffix can exceed this conservative bound and remain
            // valid there; leave that boundary to the unchanged original path.
            guard count <= 250_000 else { return try interpretOriginalBody() }
        }
        // Prepare the continuation first, so its resource/grammar diagnostics
        // cannot leave behind an assignment which the ordinary replacement
        // failed to reach. Its materialization retains the normal token cap.
        let continuation = Array(body.dropFirst(5))
        // This slice becomes a new literal body array even when the following
        // replacement can share a splice. Account for that real copy as well.
        allocated += continuation.count
        guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded") }
        try installMacroReplacement(continuation, arguments: arguments)
        try spend()
        try JobDeadline.check()
        textGroupBoundary()
        storeTokenList(register, value, global: false)
        point = body[4].point
        try finishAssignment()
        return true
    }
}
