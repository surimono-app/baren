import BarenParagraph

/// Glue selected while packing an explicit Japanese horizontal box. UpTeX
/// looks up these registers at the closing brace, after nested groups restore.
package struct JapaneseSpacing: Equatable, Sendable {
    var breakCodes: [Int: JapaneseBreakPenalty] = [:]
    var widowPenalty = 0
    var betweenJapanese: TeXGlue?
    var betweenScripts: TeXGlue?
    var latinCodes: [Int: Int]
    var japaneseCodes: [Int: Int]

    func latinCode(_ value: Int) -> Int {
        latinCodes[value] ?? Self.defaultLatinCode(value)
    }

    static func defaultLatinCode(_ value: Int) -> Int {
        (48...57).contains(value) || (65...90).contains(value) || (97...122).contains(value) ? 3 : 0
    }
}

package struct JapaneseSpacingParameters: Equatable, Sendable {
    let betweenJapanese: TeXGlue?
    let betweenScripts: TeXGlue?
    let widowPenalty: Int
}

package enum JapaneseCodeChange: Sendable {
    case latin(Int, Int?)
    case japanese(Int, Int?)
    case penalty(Int, before: Bool, amount: Int?)
}

struct JapaneseCodeIndex: Hashable, Comparable {
    enum Table: Int { case latin, japanese, penalty }
    let table: Table
    let index: Int

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.table.rawValue, lhs.index) < (rhs.table.rawValue, rhs.index)
    }
}

extension EngineJob {
    var japaneseSpacingParameters: JapaneseSpacingParameters {
        JapaneseSpacingParameters(betweenJapanese: state.autoJapaneseSpacing ? glue(.parameter("kanjiskip")) : nil,
                                  betweenScripts: state.autoMixedSpacing ? glue(.parameter("xkanjiskip")) : nil,
                                  widowPenalty: state.japaneseWidowPenalty)
    }

    // Install the initial register tables once. Later assignments emit single
    // entries, including deletions when a TeX group restores an unset value.
    func initializeJapaneseSpacing() {
        let parameters = japaneseSpacingParameters
        emit(.japaneseParagraphSettings(JapaneseSpacing(breakCodes: state.japaneseBreakCodes,
            widowPenalty: parameters.widowPenalty, betweenJapanese: parameters.betweenJapanese,
            betweenScripts: parameters.betweenScripts, latinCodes: state.japaneseLatinSpacingCodes,
            japaneseCodes: state.japaneseSpacingCodes)))
        emittedJapaneseParameters = parameters
    }

    func synchronizeJapaneseParagraphSettings(force: Bool = false) {
        guard let previous = emittedJapaneseParameters else {
            if force { initializeJapaneseSpacing() }
            return
        }
        let params = japaneseSpacingParameters
        if params != previous {
            emit(.japaneseSpacingParameters(params))
            emittedJapaneseParameters = params
        }
    }

    func recordJapaneseCode(_ key: JapaneseCodeIndex, global: Bool) {
        if !global && !saved.isEmpty { localJapaneseCodes[saved.count, default: []].insert(key) }
        emitJapaneseCode(key)
    }

    func emitJapaneseCode(_ key: JapaneseCodeIndex) {
        guard emittedJapaneseParameters != nil else { return }
        let change: JapaneseCodeChange
        switch key.table {
        case .latin: change = .latin(key.index, state.japaneseLatinSpacingCodes[key.index])
        case .japanese: change = .japanese(key.index, state.japaneseSpacingCodes[key.index])
        case .penalty:
            let value = state.japaneseBreakCodes[key.index]
            change = .penalty(key.index, before: value?.before ?? false, amount: value?.amount)
        }
        emit(.japaneseCodeChange(change))
    }

    func spacingIndex(_ name: String, depth: Int? = nil) throws -> Int {
        let value = try integer(deferBranchAt: depth)
        if engineProfile == .pTeX, name != "xspcode", value > 255 {
            let unicode = PTeXCharacters.convert(value, using: "toucs")
            guard unicode >= 0 else { throw fail("Invalid pTeX spacing character") }
            return unicode
        }
        let maximum = name == "xspcode" ? 255 : 0x10ffff
        guard (0...maximum).contains(value) else { throw fail("Character outside supported " + name + " range") }
        return value
    }

    func assignSpacingCode(_ name: String, global: Bool) throws {
        let index = try spacingIndex(name)
        try scanOptionalEquals()
        let code = try integer()
        guard (0...3).contains(code) else { throw fail("Invalid " + name + " value outside 0...3") }
        if name == "xspcode" {
            state.japaneseLatinSpacingCodes[index] = code
            if global { for i in saved.indices { saved[i].japaneseLatinSpacingCodes[index] = code } }
        } else {
            state.japaneseSpacingCodes[index] = code
            if global { for i in saved.indices { saved[i].japaneseSpacingCodes[index] = code } }
        }
        recordJapaneseCode(.init(table: name == "xspcode" ? .latin : .japanese, index: index), global: global)
    }
}

extension Fragment {
    // A sealed hbox contributes only its first and last character to outer
    // automatic spacing. Intrinsic JFM programs do not cross a box boundary.
    var spacingLeftEdge: JapaneseSpacingEdge? {
        if isInlineMathBoundary { return .math }
        if let japanese { return .japanese(japanese) }
        if let byte = text.utf8.first, byte < 128 { return .latin(Int(byte)) }
        if let encodedGlyph { return .latin(Int(encodedGlyph.slot)) }
        return nil
    }

    var spacingRightEdge: JapaneseSpacingEdge? {
        if isInlineMathBoundary { return .math }
        if let japanese { return .japanese(japanese) }
        if let byte = text.utf8.last, byte < 128 { return .latin(Int(byte)) }
        if let encodedGlyph { return .latin(Int(encodedGlyph.slot)) }
        return nil
    }
}

private extension Fragment {
    var transparentForJapaneseBoxEdge: Bool {
        japaneseBoxPadding || mark != nil || horizontalPenalty != nil
    }
}

extension Array where Element == Fragment {
    // For automatic spacing, search only the enclosing box. Empty children,
    // penalties and whatsits are transparent. Real glue and kern nodes stop
    // the search even at zero width.
    func japaneseBoxStart(from start: Int = 0, to end: Int? = nil) -> JapaneseSpacingEdge? {
        var i = start
        let limit = end ?? count
        while i < limit, self[i].transparentForJapaneseBoxEdge { i += 1 }
        return i < limit ? self[i].spacingLeftEdge : nil
    }

    func japaneseBoxEnd(from start: Int = 0, to end: Int? = nil) -> JapaneseSpacingEdge? {
        var i = end ?? count
        while i > start {
            i -= 1
            if !self[i].transparentForJapaneseBoxEdge { return self[i].spacingRightEdge }
        }
        return nil
    }
}

enum JapaneseSpacingEdge {
    case math
    case boundary
    case japanese(JapaneseGlyph)
    case latin(Int)

    // pTeX uses the xspcode of the digit zero for both inline-math
    // boundaries, independently of the contents of the formula.
    var mixedSpacingEdge: Self {
        if case .math = self { return .latin(48) }
        return self
    }
}

enum JapaneseAdjustment {
    case kern(Int64)
    case glue(TeXGlue, automatic: Bool)
}

extension JapaneseSpacing {
    func adjustment(left: JapaneseSpacingEdge, right: JapaneseSpacingEdge, leftSealed: Bool, rightSealed: Bool, inhibited: Bool) throws -> [JapaneseAdjustment] {
        func measured(_ font: JapaneseFontSelection, _ l: Int, _ r: Int) throws -> JapaneseAdjustment? {
            guard !inhibited, let action = try font.pairAdjustment(from: l, to: r) else { return nil }
            switch action {
            case .kern(let width): return .kern(width)
            case .glue(let width, let stretch, let shrink):
                return .glue(TeXGlue(widthSP: width, stretch: .init(amountSP: stretch), shrink: .init(amountSP: shrink)), automatic: false)
            }
        }
        if leftSealed || rightSealed {
            // The outside Japanese character alone can supply JFM glue
            // against the virtual type-zero boundary of a nested hbox.
            if !leftSealed, case .japanese(let a) = left, let action = try measured(a.font, a.code, 0) { return [action] }
            if !rightSealed, case .japanese(let b) = right, let action = try measured(b.font, 0, b.code) { return [action] }
        }
        switch (left.mixedSpacingEdge, right.mixedSpacingEdge) {
        case (.japanese(let a), .japanese(let b)):
            if leftSealed || rightSealed { return betweenJapanese.map { [.glue($0, automatic: true)] } ?? [] }
            if a.font == b.font {
                if let action = try measured(a.font, a.code, b.code) { return [action] }
            } else {
                // A font change closes the left JFM program against type zero
                // and starts the right program at its own size. Both may add glue.
                let edges = try [measured(a.font, a.code, 0), measured(b.font, 0, b.code)].compactMap { $0 }
                if !edges.isEmpty { return edges }
            }
            return betweenJapanese.map { [.glue($0, automatic: true)] } ?? []
        case (.japanese(let a), .latin(let b)):
            if !leftSealed && !rightSealed, let action = try measured(a.font, a.code, 0) { return [action] }
            guard latinCode(b) & (japaneseCodes[a.code] ?? 3) & 1 != 0 else { return [] }
        case (.latin(let a), .japanese(let b)):
            if !leftSealed && !rightSealed, let action = try measured(b.font, 0, b.code) { return [action] }
            guard latinCode(a) & (japaneseCodes[b.code] ?? 3) & 2 != 0 else { return [] }
        default: return []
        }
        return betweenScripts.map { [.glue($0, automatic: true)] } ?? []
    }
}
