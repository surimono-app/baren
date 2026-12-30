import BarenParagraph

struct JapaneseBreakPenalty: Equatable, Sendable {
    let before: Bool
    let amount: Int

    func value(before: Bool) -> Int { self.before == before ? amount : 0 }
}

// Most Latin words never carry Japanese boundary data. Keep the measured
// edges behind an immutable reference so ordinary line segments stay compact.
final class JapaneseParagraphBoundary: Sendable {
    let left: JapaneseSpacingEdge
    let right: JapaneseSpacingEdge
    let penalty: Int64
    let hasPenaltyNode: Bool
    let leftSealed: Bool
    let rightSealed: Bool
    let inhibited: Bool

    init(left: JapaneseSpacingEdge, right: JapaneseSpacingEdge, explicit: Int64?, post: Int, pre: Int,
         leftSealed: Bool, rightSealed: Bool, inhibited: Bool) {
        self.left = left
        self.right = right
        // Match ParagraphWord.breakPenalty even with a 32-bit Wasm Int.
        penalty = (explicit ?? 0) + Int64(post) + Int64(pre)
        // Opposite kinsoku penalties can cancel without removing the node.
        hasPenaltyNode = explicit != nil || post != 0 || pre != 0
        self.leftSealed = leftSealed
        self.rightSealed = rightSealed
        self.inhibited = inhibited
    }
}

final class JapaneseParagraphTail: Sendable {
    let glue: TeXGlue
    let source: SourcePoint

    init(_ glue: TeXGlue, at source: SourcePoint) {
        self.glue = glue
        self.source = source
    }
}

extension JapaneseSpacingEdge {
    var code: Int {
        switch self {
        case .boundary, .math: return -1
        case .japanese(let glyph): return glyph.code
        case .latin(let code): return code
        }
    }

    var isJapanese: Bool {
        if case .japanese = self { return true }
        return false
    }
}

extension EngineJob {
    func assignJapaneseBreakPenalty(_ name: String, global: Bool) throws {
        if name == "jcharwidowpenalty" {
            try scanOptionalEquals()
            let value = try integer()
            state.japaneseWidowPenalty = value
            if global { for i in saved.indices { saved[i].japaneseWidowPenalty = value } }
            return
        }
        let index = try spacingIndex(name)
        try scanOptionalEquals()
        let amount = try integer()
        // The engine stores one kind per character. A later assignment to
        // the other side replaces its kind even when the new value is zero.
        let value = JapaneseBreakPenalty(before: name == "prebreakpenalty", amount: amount)
        state.japaneseBreakCodes[index] = value
        if global { for i in saved.indices { saved[i].japaneseBreakCodes[index] = value } }
        recordJapaneseCode(.init(table: .penalty, index: index), global: global)
    }
}

extension EngineJob {
    // Values of the 2023-02-14 pLaTeX and 2023-02-14u04 upLaTeX formats.
    // This applies at class startup. Primitive-only input retains INITEX values.
    func installJapaneseParagraphDefaults() {
        state.autoJapaneseSpacing = true
        state.autoMixedSpacing = true
        state.japaneseWidowPenalty = 500
        state.glues[.parameter("kanjiskip")] = TeXGlue(stretch: .init(amountSP: 26214), shrink: .init(amountSP: 32768))
        // pldefs.ltx and upldefs.ltx assign .25zw once, with the format's
        // initial Japanese font. The widths are 630598 and 630600 sp.
        let interscript: Int64 = engineProfile == .pTeX ? 157649 : 157650
        state.glues[.parameter("xkanjiskip")] = TeXGlue(widthSP: interscript,
            stretch: .init(amountSP: 65536), shrink: .init(amountSP: 65536))
        if engineProfile == .pTeX {
            installPTeXBreakCodes()
        } else {
            installUpTeXBreakCodes()
        }
        for c in "([`".unicodeScalars {
            state.japaneseLatinSpacingCodes[Int(c.value)] = 1
        }
        for c in ")]':;,.".unicodeScalars {
            state.japaneseLatinSpacingCodes[Int(c.value)] = 2
        }
        for code in 128...255 { state.japaneseLatinSpacingCodes[code] = 3 }
        initializeJapaneseSpacing()
    }

    /// The pLaTeX format loads kinsoku.tex with JIS X 0208 input. A character
    /// has exactly one penalty side. In particular Japanese double quotes use
    /// 5000 and iteration marks have different settings in the two formats.
    private func installPTeXBreakCodes() {
        let penalties = [
            (true, 10000, "！!\"'),-.:;?]、。，．・：；？゛゜´々ー’）〕］｝〉》」』】"),
            (true, 5000, "”"), (true, 500, "%&*+/"), (true, 250, "…‥"),
            (true, 200, "＋－＝％＆"), (true, 150, "ぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶ"),
            (false, 10000, "([`｀‘（〔［｛〈《「『【"), (false, 5000, "“"),
            (false, 500, "#$"), (false, 200, "＄＃")
        ]
        for (before, amount, characters) in penalties {
            for character in characters.unicodeScalars {
                state.japaneseBreakCodes[Int(character.value)] = JapaneseBreakPenalty(before: before, amount: amount)
            }
        }
        for (value, characters) in [(0, "―～…￥"), (1, "、。，．：；？！’”）〕］｝〉》」』】°′″"), (2, "‘“（〔［｛〈《「『【")] {
            for character in characters.unicodeScalars { state.japaneseSpacingCodes[Int(character.value)] = value }
        }
    }

    private func installUpTeXBreakCodes() {
        for c in "—―〜～…¥￥".unicodeScalars {
            state.japaneseSpacingCodes[Int(c.value)] = 0
        }
        for c in "、。，．：；？！）］｝’”〕〉》」』】°′″⦆｠〙〗»〟‼⁇⁈⁉ªº¹²³™｡､｣".unicodeScalars {
            state.japaneseSpacingCodes[Int(c.value)] = 1
        }
        for c in "（［｛‘“〔〈《「『【⦅｟〘〖«〝¡¿€｢".unicodeScalars {
            state.japaneseSpacingCodes[Int(c.value)] = 2
        }
        for c in "＃＄".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: false, amount: 200)
        }
        for c in "#$".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: false, amount: 500)
        }
        for c in "`([｀‘“（｛［〔〈《「『【⦅｟〘〖«〝¡¿€｢".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: false, amount: 10000)
        }
        for c in "ぁぃぅぇぉっゃゅょゎァィゥェォッャュョヮヵヶゕゖㇰㇱㇲㇳㇴㇵㇶㇷㇸㇹㇺㇻㇼㇽㇾㇿ".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: true, amount: 150)
        }
        for c in "＋−－＝％＆".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: true, amount: 200)
        }
        for c in "…‥".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: true, amount: 250)
        }
        for c in "%&*+/".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: true, amount: 500)
        }
        for c in "!\u{22}')-.,;?:]、。，．・：；？！゛゜´々’”）｝］〕〉》」』】ーヽヾゝゞ〳〴〵〻⦆｠〙〗»〟‼⁇⁈⁉ː·ªº¹²³™｡､ﾞﾟ｣".unicodeScalars {
            state.japaneseBreakCodes[Int(c.value)] = JapaneseBreakPenalty(before: true, amount: 10000)
        }
    }
}
