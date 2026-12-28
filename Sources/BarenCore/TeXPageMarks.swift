// TeX stores expanded tokens. A mark with an empty payload still counts as
// the first mark if it precedes other marks of its class in the same box.
package struct TeXPageMark: Sendable {
    let number: Int
    let tokens: [TeXToken]
}

enum ColumnMark {
    case running(RunningMark)
    case tex(TeXPageMark)
}

extension TeXPageMark {
    /// Keep the former text-only footer adapter working without expanding or
    /// discarding material. The real tokens remain in the TeX mark snapshot.
    var legacyRunningMark: RunningMark? {
        guard number == 0 else { return nil }
        var cursor = 0
        func group() -> [TeXToken]? {
            guard cursor < tokens.count, tokens[cursor].symbol.category == 1 else { return nil }
            cursor += 1
            let start = cursor
            var depth = 1
            while cursor < tokens.count {
                let token = tokens[cursor]
                cursor += 1
                if token.symbol.category == 1 { depth += 1 }
                if token.symbol.category == 2 { depth -= 1 }
                if depth == 0 { return Array(tokens[start..<(cursor - 1)]) }
            }
            return nil
        }
        guard let left = group(), let right = group(), cursor == tokens.count else { return nil }
        func text(_ input: [TeXToken]) -> RunningHeadText {
            var result = RunningHeadText()
            var separator = 0
            for token in input {
                let symbol = token.symbol
                if symbol.category == 1 || symbol.category == 2 { continue }
                if symbol.name == "relax" || symbol.name == "protect" { continue }
                let value: String
                let control = symbol.name == " "
                if let literal = symbol.literal, let cat = symbol.category,
                   [10, 11, 12].contains(cat) || cat >= 16 { value = literal }
                else if let name = symbol.name, ["%", "#", "$", "_", "&", "{", "}", " "].contains(name) { value = name }
                else {
                    result.legacyDiagnostic = "Formatted running marks in the legacy outer-folio layout are unsupported: " + symbol.notation
                    continue
                }
                result.text += value
                if value == " " {
                    if control { result.controlSpaces.insert(separator) }
                    separator += 1
                }
            }
            return result
        }
        return RunningMark(left: text(left), right: text(right))
    }
}

package struct TeXMarkSnapshot: Sendable {
    var top: [Int: [TeXToken]] = [:]
    var first: [Int: [TeXToken]] = [:]
    var bottom: [Int: [TeXToken]] = [:]

    // Preserve the primitives behind the names temporarily rebound by
    // LaTeX's \@setmarks. Both numbered marks and saved aliases use them.
    var primitiveZero: (top: [TeXToken], first: [TeXToken])?

    mutating func advance<S: Sequence>(_ marks: S) where S.Element == TeXPageMark {
        primitiveZero = nil
        top = bottom
        first = top
        var seen = Set<Int>()
        for mark in marks {
            if seen.insert(mark.number).inserted { first[mark.number] = mark.tokens }
            bottom[mark.number] = mark.tokens
        }
    }
}

extension EngineJob {
    func readMark(_ name: String) throws -> TeXPageMark {
        let number = try name == "marks" ? countIndex() : 0
        var opening = try expandedOperand("opening brace of mark")
        while primitiveName(opening) == "relax" { opening = try expandedOperand("opening brace of mark") }
        guard opening.symbol.category == 1 || primitiveName(opening) == "bgroup" else {
            throw fail("Expected opening brace of mark")
        }
        restrictedScanDepth += 1
        defer { restrictedScanDepth -= 1 }
        let tokens = try expandedListBody(use: .expandedText, balanced: true)
        return TeXPageMark(number: number, tokens: tokens)
    }

    // The first output stores one expansion of \topmark before the
    // second column can change its definition. Keep the ordinary
    // primitive value in the snapshot unless the name was rebound.
    func expandedColumnTopMark(_ marks: TeXMarkSnapshot) throws -> [TeXToken]? {
        switch getMeaning(controlToken("topmark")) {
        case .alias(.control("firstmark"))?: return marks.first[0] ?? []
        case .alias(.control("botmark"))?: return marks.bottom[0] ?? []
        case .macro(let macro)? where macro.prefix.isEmpty && macro.delimiters.isEmpty
                && macro.optionalFirst == nil && macro.documentArguments == nil:
            return try replacingParameters(in: macro.body.tokens(in: self), arguments: [])
        default: return nil
        }
    }

    // \@outputdblcol gives the two names local macro definitions before
    // \@outputpage. A later hook can change them again in the same group.
    func bindColumnHeadMarks(_ marks: TeXMarkSnapshot) {
        guard marks.primitiveZero != nil else { return }
        func bind(_ name: String, _ tokens: [TeXToken]) {
            // The token list supplied by \the is a literal replacement.
            var body: [TeXToken] = []
            for token in tokens {
                if token.symbol.category == 6 { body.append(token) }
                body.append(token)
            }
            let macro = TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil)
            assign(.control(name), .macro(macro), global: false, applyingGlobalDefinitions: false)
        }
        bind("topmark", marks.top[0] ?? [])
        bind("firstmark", marks.first[0] ?? [])
    }

    func readMarkValue(_ name: String, deferBranchAt depth: Int?) throws -> [TeXToken] {
        let number = try name.hasSuffix("marks") ? countIndex(deferBranchAt: depth) : 0
        if name.hasPrefix("split") {
            return name.hasPrefix("splitfirst") ? splitMarks.first[number] ?? [] : splitMarks.bottom[number] ?? []
        }
        let marks: TeXMarkSnapshot
        if let activeOutputMarks {
            marks = activeOutputMarks
        } else if pageProfileActive {
            try advanceLayoutProbe()
            marks = pageProbe?.currentTeXMarks ?? TeXMarkSnapshot()
        } else {
            return []
        }
        if number == 0, let saved = marks.primitiveZero {
            if name.hasPrefix("top") { return saved.top }
            if name.hasPrefix("first") { return saved.first }
        }
        if name.hasPrefix("top") { return marks.top[number] ?? [] }
        if name.hasPrefix("first") { return marks.first[number] ?? [] }
        return marks.bottom[number] ?? []
    }
}
