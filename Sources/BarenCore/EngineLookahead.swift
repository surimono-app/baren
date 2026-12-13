// A description of immutable replacement tokens, never of their meanings.
// The same definition can select different arms after a local assignment.
enum LookaheadProgram {
    case select

    init?(_ b: [TeXToken]) {
        // \ifx A B \let R X \else \ifx A C \let R Y \else \let R Z \fi \fi R
        guard b.count == 20, b[0].symbol == .control("ifx"),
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
    // The ordinary reader still executes the selected assignment and the
    // continuation. In particular the latter sees the caller's if level.
    func selectedAssignment(_ b: [TeXToken]) -> (frame: TeXFrame, tests: Int)? {
        guard isOriginalPrimitive(b[0]), isOriginalPrimitive(b[3]),
              isOriginalPrimitive(b[6]), isOriginalPrimitive(b[17]),
              conditions.count <= 510, conditions.last?.branch != .scanning else { return nil }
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
