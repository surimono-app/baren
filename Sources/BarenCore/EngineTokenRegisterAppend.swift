extension EngineJob {
    // Lower this ordinary-execution sequence only:
    //   \expandafter\storedtoks\expandafter{\the\storedtoks <tail>}
    // A numbered token register holds a complete balanced general text. Copy
    // that already-scanned prefix directly and scan only the new tail, instead
    // of putting the prefix back through raw/groupBody. Literal parameter
    // characters, token categories, protection and source points stay intact.
    // Live primitive/register meanings, rather than helper names, select it.
    func executeTokenRegisterAppend(_ token: TeXToken) throws -> Bool {
        guard nfssBodyAcquisition == nil, token.symbol == .control("expandafter"), isOriginalPrimitive(token),
              !token.protected, !token.frozenRelax, !token.alignmentEnd,
              !globalNext, !longNext, !protectedNext, !outerNext,
              state.globalDefinitions == 0, afterAssignmentToken == nil,
              !hasDefinedOuterMacro, tabularCellDepth == nil, primitiveAlignmentEntry == nil,
              !isPackingRunningHead, !isPackingStandardOutputLayer,
              expansionDepth == 0, frames.count < 506,
              let frame = frames.last, frame.reader == nil, frame.optionExecution == nil,
              frame.cursor <= frame.tokenCount - 5 else { return false }

        let start = frame.cursor
        let target = frame.token(at: start)
        let expansion = frame.token(at: start + 1)
        let opening = frame.token(at: start + 2)
        let retrieval = frame.token(at: start + 3)
        let source = frame.token(at: start + 4)
        guard expansion.symbol == .control("expandafter"), isOriginalPrimitive(expansion),
              opening.symbol.category == 1,
              retrieval.symbol == .control("the"), isOriginalPrimitive(retrieval),
              [target, expansion, opening, retrieval, source].allSatisfy({
                  !$0.protected && !$0.frozenRelax && !$0.alignmentEnd
              }),
              case .tokenRegister(let register)? = getMeaning(target), register >= 0,
              case .tokenRegister(let sourceRegister)? = getMeaning(source),
              sourceRegister == register else { return false }

        let prefix = state.tokenLists[register] ?? []
        guard prefix.count < 250_000 else { return false }
        try JobDeadline.check()
        // The merged token array still consumes the old prefix's allocation
        // budget. Only the generated prefix's second dispatch/scan disappears;
        // the five input tokens and the new tail retain their ordinary charge.
        allocated += prefix.count
        guard allocated <= 5_000_000 else { throw fail("TeX expansion limit exceeded", at: source.point) }
        try spend(5)
        try JobDeadline.check()
        textGroupBoundary()
        frame.cursor += 5
        let tokens = try groupBody(startingWith: prefix, storing: true)
        storeTokenList(register, tokens, global: false)
        try finishAssignment()
        return true
    }
}
