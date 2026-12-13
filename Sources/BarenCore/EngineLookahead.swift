// A description of immutable replacement tokens, never of their meanings.
// The same definition can select different arms after a local assignment.
enum LookaheadProgram {
    case select
    case prepare

    // \let D=#1 \def Y{#2} \def N{#3} \futurelet T K
    private static func preparesLookahead(_ b: [TeXToken]) -> Bool {
        guard b[0].symbol == .control("let"), b[2].symbol == .character("=", 12),
              b[5].symbol == .control("def"), b[11].symbol == b[5].symbol,
              b[17].symbol == .control("futurelet"),
              b[3].symbol.category == 6, b[4].symbol == .character("1", 12),
              b[8].symbol.category == 6, b[9].symbol == .character("2", 12),
              b[14].symbol.category == 6, b[15].symbol == .character("3", 12),
              b[7].symbol.category == 1, b[10].symbol.category == 2,
              b[13].symbol.category == 1, b[16].symbol.category == 2,
              b[18].symbol.name != nil, b[19].symbol.name != nil,
              b.allSatisfy({ $0.spelling == .single && !$0.alignmentEnd &&
                  $0.alignmentRead == 0 && !$0.protected && !$0.frozenRelax }) else { return false }
        // Require actual control tokens (a subset of definitionTarget).
        // Do not change a later instruction or enable mid-call page actions.
        for i in [1, 6, 12] {
            guard let name = b[i].symbol.name,
                  !["let", "def", "futurelet", "thepage", "c@page", "the", "@texttop"].contains(name) else { return false }
        }
        return true
    }

    init?(_ b: [TeXToken]) {
        guard b.count == 20 else { return nil }
        if Self.preparesLookahead(b) { self = .prepare; return }
        // \ifx A B \let R X \else \ifx A C \let R Y \else \let R Z \fi \fi R
        guard b[0].symbol == .control("ifx"),
              b[3].symbol == .control("let"), b[6].symbol == .control("else"),
              b[7].symbol == b[0].symbol, b[8].symbol == b[1].symbol,
              b[10].symbol == b[3].symbol, b[11].symbol == b[4].symbol,
              b[13].symbol == b[6].symbol, b[14].symbol == b[3].symbol,
              b[15].symbol == b[4].symbol, b[17].symbol == .control("fi"),
              b[18].symbol == b[17].symbol, b[19].symbol == b[4].symbol,
              b[4].symbol != b[3].symbol, b.allSatisfy({
                  $0.symbol.name != nil && $0.spelling == .single && !$0.alignmentEnd &&
                  $0.alignmentRead == 0 && !$0.protected && !$0.frozenRelax
              }) else { return nil }
        self = .select
    }
}

extension EngineJob {
    // The argument reader has already checked balance and restricted input.
    // Share its values directly rather than constructing and then scanning
    // two replacement groups. Leave all actual lookahead on the input stack.
    func preparedLookahead(_ b: [TeXToken], _ args: [[TeXToken]]) throws
        -> (test: TeXMeaning, yes: TeXMacro, no: TeXMacro)? {
        guard args.count == 3, args[0].count == 1,
              let key = args[0].first, key.symbol.category != 10, key.spelling == .single,
              !key.protected, !key.frozenRelax, !key.alignmentEnd, key.alignmentRead == 0,
              args[1].count <= 256, args[2].count <= 256,
              preamble, !document, !isPackingRunningPageMaterial, !isPackingRunningHead,
              state.globalDefinitions == 0, conditions.last?.branch != .scanning,
              isOriginalPrimitive(b[0]), isOriginalPrimitive(b[5]), isOriginalPrimitive(b[17]) else { return nil }
        // Let the original reader handle parameter escaping and diagnostics
        // at the exact closing brace of any invalid definition.
        for i in 1...2 where args[i].contains(where: { $0.symbol.category == 6 }) { return nil }
        func definition(_ body: [TeXToken]) throws -> TeXMacro {
            var macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
            try macro.validateDefinition(in: self)
            return macro
        }
        let test = getMeaning(key) ?? (isDefined(key.symbol) ? .alias(key.symbol) : .undefined)
        return try (test, definition(args[1]), definition(args[2]))
    }

    // The ordinary reader still executes the selected assignment and the
    // continuation. In particular the latter sees the caller's if level.
    func selectedAssignment(_ b: [TeXToken]) -> (frame: TeXFrame, tests: Int)? {
        guard isOriginalPrimitive(b[0]), isOriginalPrimitive(b[3]),
              isOriginalPrimitive(b[6]), isOriginalPrimitive(b[17]),
              conditions.count <= Self.conditionalNestingLimit - 2, conditions.last?.branch != .scanning else { return nil }
        // pass_text reads live aliases even in skipped operands. An assignment
        // of an alias can also change the commands seen by the *next* skip.
        for k in [1, 2, 4, 5, 9, 12, 16] {
            if let name = primitiveName(b[k]),
               conditionalCode(name) != nil || name == "fi" || name == "else" || name == "or" {
                return nil
            }
        }
        let start = sameMeaning(b[1], b[2]) ? 3 : (sameMeaning(b[1], b[9]) ? 10 : 14)
        let tokens = TeXTokenSegments([b[start..<(start + 3)], b[19...]])
        return (TeXFrame(tokens), start == 3 ? 1 : 2)
    }
}
