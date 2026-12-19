// A definition records literal groups and ASCII stems independently of
// any control meaning or argument. At binding, after checking balance,
// a stem can include one verified byte from an adjacent substitution.
// The resulting offsets and spelling belong to this expansion alone.
struct BoundMacroGroups {
    let lengths: [Int: Int]
    let names: [Int: String]
    let paragraphFree: Bool
    let markerFree: Bool

    // A delimiter or lookahead can leave the cursor partway through a
    // verified ASCII spelling. A single name admits any starting offset.
    // For multiple names retain the bounded exact and one-byte lookups.
    // Neither end may escape the current occurrence of a substitution.
    func nameFragment(at position: Int, from lower: Int, to end: Int) -> String? {
        guard lower <= position, end - position >= 2, !names.isEmpty else { return nil }
        if let word = names[position], word.utf8.count <= end - position { return word }
        guard position > lower else { return nil }
        let start: Int, word: String
        if names.count == 1, let only = names.first {
            start = only.key
            word = only.value
        } else {
            start = position - 1
            guard let previous = names[start] else { return nil }
            word = previous
        }
        guard lower <= start, start < position, word.utf8.count <= end - start,
              word.utf8.count >= position - start + 2 else { return nil }
        return String(decoding: word.utf8.dropFirst(position - start), as: UTF8.self)
    }
}

final class MacroGroupIndex {
    private struct Position {
        let original: Int
        let substitutions: Int
    }

    private struct Name {
        let start: Position
        let text: String
        let followingParameter: Int?
    }

    // Kept only while validating the body. Invalid grouping or an input
    // boundary disables both indexes. The position and name tables have
    // independent bounds and are not required for conditional edges.
    final class Builder {
        private let count: Int
        private var openings: [Position] = []
        private var groups: [(Position, Position)] = []
        private var shortGroups: [(Position, Position)] = []
        private var firstMarker: Int?
        private var suffix = 0
        private var parameters: [Int] = []
        private var positionLimitExceeded = false
        private var hasSubstitution = false
        private var hasParagraph = false
        private var invalid = false
        private var nameStart: Position?
        private var nameBytes: [UInt8] = []
        private var names: [Name]?

        init?(count: Int, indexNames: Bool = true) {
            // Two verified bytes already replace more than one raw read.
            // A two-token body can be followed by endcsname on the caller.
            guard (2...8192).contains(count) else { return nil }
            self.count = count
            names = indexNames ? [] : nil
        }

        private func endName(before parameter: Int? = nil) {
            guard let start = nameStart else { return }
            defer {
                nameStart = nil
                nameBytes.removeAll(keepingCapacity: true)
            }
            guard (2...64).contains(nameBytes.count) else { return }
            guard let n = names?.count, n < 64 else { return }
            names?.append(Name(start: start, text: String(decoding: nameBytes, as: UTF8.self),
                               followingParameter: parameter))
        }

        func observe(_ token: TeXToken, at offset: Int) {
            guard !invalid else { return }
            if token.alignmentEnd || token.symbol == .loaderBoundary { invalid = true; return }
            if let n = names?.count, n < 64, let byte = token.indexableASCII {
                if nameStart == nil { nameStart = Position(original: offset, substitutions: parameters.count) }
                if nameBytes.count <= 64 { nameBytes.append(byte) }
                return
            }
            endName()
            switch token.symbol.category {
            case 1:
                guard openings.count < 32 else { invalid = true; return }
                openings.append(Position(original: offset + 1, substitutions: parameters.count))
            case 2:
                guard let start = openings.popLast() else { invalid = true; return }
                let end = Position(original: offset, substitutions: parameters.count)
                if offset - start.original >= 5 {
                    guard groups.count < 64 else { invalid = true; return }
                    groups.append((start, end))
                } else if offset - start.original >= 2, shortGroups.count < 64 {
                    // Spend spare slots on short groups only after the
                    // original, longer ranges have all been recorded.
                    shortGroups.append((start, end))
                }
            default:
                if token.symbol == .control("par") { hasParagraph = true }
            }
        }

        // Zero is an encoded literal parameter marker. The others are
        // one-based parameter numbers in the order they occur in the body.
        func observeParameter(_ number: Int, marker: TeXToken, operand: TeXToken, offset: Int) {
            guard !invalid, !marker.alignmentEnd, !operand.alignmentEnd else {
                invalid = true
                return
            }
            endName(before: number == 0 ? nil : number)
            if firstMarker == nil { firstMarker = offset }
            suffix = count - offset - 2
            // Group and name offsets require a position per occurrence.
            // Conditional edges need only the endpoints and whether every
            // marker substitutes a parameter. Keep observing late markers
            // and input boundaries without growing the offset table.
            if number != 0 { hasSubstitution = true }
            if parameters.count < 64 { parameters.append(number) }
            else { positionLimitExceeded = true }
        }

        func conditionalEdges() -> ConditionalEdges? {
            let prefix = firstMarker ?? count
            // A doubled marker contributes exactly its second token,
            // always a literal category-6 character. Like any other
            // fixed token its position depends only on the definition
            // and the widths of the preceding substitutions. Count both
            // input markers outside the unchanged prefix and suffix.
            let canBind = hasSubstitution
            // A literal edge also guarantees a nonempty expansion even
            // when every argument is empty.
            guard !invalid, openings.isEmpty, prefix >= 5 || suffix >= 5 ||
                  (canBind && prefix + suffix > 0 && count >= 7) else { return nil }
            return ConditionalEdges(prefix: prefix, suffix: suffix, acceptsLiteralArguments: canBind)
        }

        func finish() -> MacroGroupIndex? {
            endName()
            let names = names ?? []
            guard !invalid, !positionLimitExceeded, openings.isEmpty else { return nil }
            let ranges = groups + shortGroups.prefix(64 - groups.count)
            guard !ranges.isEmpty || !names.isEmpty else { return nil }
            return MacroGroupIndex(count: count, groups: ranges, names: names,
                                   parameters: parameters, hasParagraph: hasParagraph)
        }
    }

    private let count: Int
    private let groups: [(Position, Position)]
    private let names: [Name]
    private let parameters: [Int]
    private let hasParagraph: Bool
    private let fixed: BoundMacroGroups?

    private init(count: Int, groups: [(Position, Position)], names: [Name],
                 parameters: [Int], hasParagraph: Bool) {
        self.count = count
        self.parameters = parameters
        self.hasParagraph = hasParagraph
        if parameters.isEmpty {
            self.groups = []
            self.names = []
            let lengths = Dictionary(uniqueKeysWithValues: groups.map { ($0.0.original, $0.1.original - $0.0.original) })
            let literals = Dictionary(uniqueKeysWithValues: names.map { ($0.start.original, $0.text) })
            fixed = BoundMacroGroups(lengths: lengths, names: literals, paragraphFree: !hasParagraph, markerFree: true)
        } else {
            self.groups = groups
            self.names = names
            fixed = nil
        }
    }

    func bind(_ arguments: [[TeXToken]], balanced: UInt16, paragraphFree: UInt16, size: Int,
              markerFree: UInt16 = 0) -> BoundMacroGroups? {
        if let fixed { return count == size ? fixed : nil }
        var shift = [0], free = !hasParagraph, noMarkers = true
        shift.reserveCapacity(parameters.count + 1)
        var delta = 0
        for parameter in parameters {
            if parameter == 0 { delta -= 1; noMarkers = false }
            else {
                let bit = UInt16(1) << (parameter - 1)
                guard parameter <= arguments.count, balanced & bit != 0 else { return nil }
                delta += arguments[parameter - 1].count - 2
                if paragraphFree & bit == 0 { free = false }
                if markerFree & bit == 0 { noMarkers = false }
            }
            shift.append(delta)
        }
        guard count + delta == size else { return nil }
        var lengths: [Int: Int] = [:]
        for (first, end) in groups {
            let start = first.original + shift[first.substitutions]
            let length = end.original + shift[end.substitutions] - start
            if length >= 2 { lengths[start] = length }
        }
        var literals: [Int: String] = [:]
        for name in names {
            let position = name.start.original + shift[name.start.substitutions]
            var text = name.text
            // A one-byte substitution immediately following a literal stem
            // needs no separate reader operation. Test the actual token,
            // never its printed spelling. Keep longer arguments independent.
            if let number = name.followingParameter, text.utf8.count < 64,
               arguments[number - 1].count == 1, let byte = arguments[number - 1][0].indexableASCII {
                text.unicodeScalars.append(Unicode.Scalar(byte))
            }
            literals[position] = text
        }
        guard !lengths.isEmpty || !literals.isEmpty else { return nil }
        return BoundMacroGroups(lengths: lengths, names: literals, paragraphFree: free, markerFree: noMarkers)
    }
}
