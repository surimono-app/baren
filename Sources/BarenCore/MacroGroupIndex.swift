// A body index describes literal groups, not the meaning of any command.
// Offsets in the validated definition become offsets in a single expansion
// only after argument scanning has proved the substitutions balanced.
struct BoundMacroGroups {
    let lengths: [Int: Int]
    let paragraphFree: Bool
}

final class MacroGroupIndex {
    private struct Position {
        let original: Int
        let substitutions: Int
    }

    // Kept only while validating the body. Discard the entire index when
    // encountering an unmatched delimiter or exceeding any metadata bound.
    final class Builder {
        private let count: Int
        private var openings: [Position] = []
        private var groups: [(Position, Position)] = []
        private var parameters: [Int] = []
        private var hasParagraph = false
        private var invalid = false

        init?(count: Int) {
            guard (8...8192).contains(count) else { return nil }
            self.count = count
        }

        func observe(_ token: TeXToken, at offset: Int) {
            guard !invalid else { return }
            if token.alignmentEnd || token.symbol == .loaderBoundary { invalid = true; return }
            switch token.symbol.category {
            case 1:
                guard openings.count < 32 else { invalid = true; return }
                openings.append(Position(original: offset + 1, substitutions: parameters.count))
            case 2:
                guard let start = openings.popLast() else { invalid = true; return }
                if offset - start.original >= 5 {
                    guard groups.count < 64 else { invalid = true; return }
                    groups.append((start, Position(original: offset, substitutions: parameters.count)))
                }
            default:
                if token.symbol == .control("par") { hasParagraph = true }
            }
        }

        // Zero is an encoded literal parameter marker. The others are
        // one-based parameter numbers in the order they occur in the body.
        func observeParameter(_ number: Int, marker: TeXToken, operand: TeXToken) {
            guard !invalid, parameters.count < 64, !marker.alignmentEnd, !operand.alignmentEnd else {
                invalid = true
                return
            }
            parameters.append(number)
        }

        func finish() -> MacroGroupIndex? {
            guard !invalid, openings.isEmpty, !groups.isEmpty else { return nil }
            return MacroGroupIndex(count: count, groups: groups, parameters: parameters, hasParagraph: hasParagraph)
        }
    }

    private let count: Int
    private let groups: [(Position, Position)]
    private let parameters: [Int]
    private let hasParagraph: Bool
    private let fixed: BoundMacroGroups?

    private init(count: Int, groups: [(Position, Position)], parameters: [Int], hasParagraph: Bool) {
        self.count = count
        self.parameters = parameters
        self.hasParagraph = hasParagraph
        if parameters.isEmpty {
            self.groups = []
            fixed = BoundMacroGroups(lengths: Dictionary(uniqueKeysWithValues:
                groups.map { ($0.0.original, $0.1.original - $0.0.original) }), paragraphFree: !hasParagraph)
        } else {
            self.groups = groups
            fixed = nil
        }
    }

    func bind(_ arguments: [[TeXToken]], balanced: UInt16, paragraphFree: UInt16, size: Int) -> BoundMacroGroups? {
        if let fixed { return count == size ? fixed : nil }
        var shift = [0], free = !hasParagraph
        shift.reserveCapacity(parameters.count + 1)
        var delta = 0
        for parameter in parameters {
            if parameter == 0 { delta -= 1 }
            else {
                let bit = UInt16(1) << (parameter - 1)
                guard parameter <= arguments.count, balanced & bit != 0 else { return nil }
                delta += arguments[parameter - 1].count - 2
                if paragraphFree & bit == 0 { free = false }
            }
            shift.append(delta)
        }
        guard count + delta == size else { return nil }
        var lengths: [Int: Int] = [:]
        for (first, end) in groups {
            let start = first.original + shift[first.substitutions]
            let length = end.original + shift[end.substitutions] - start
            if length >= 5 { lengths[start] = length }
        }
        return lengths.isEmpty ? nil : BoundMacroGroups(lengths: lengths, paragraphFree: free)
    }
}
