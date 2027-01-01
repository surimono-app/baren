import BarenParagraph

/// Experimental typesetting for a run of horizontal body text. The two
/// 10 pt profiles model a subset of two JFMs and their line and page settings.
/// The caller shapes the run. Positions are in sp and ranges count Unicode
/// scalars, including any punctuation set in a half-width cell.
package enum LuaJapaneseParagraph {
    package enum Profile: Sendable {
        case ltjsarticle
        case jlreq

        package var emSP: Int64 { self == .ltjsarticle ? 606_020 : 655_360 }
        package var textWidthSP: Int64 { self == .ltjsarticle ? 29_694_980 : 28_835_847 }
    }

    /// One nonmissing glyph per scalar, with nominal Japanese advances
    /// and the shaped Latin advances (including horizontal kerning).
    package struct Glyph: Sendable {
        package let id: UInt16
        package let advanceSP: Int64

        package init(id: UInt16, advanceSP: Int64) {
            self.id = id
            self.advanceSP = advanceSP
        }
    }

    /// A candidate between two capital letters, after `after` source scalars.
    /// If taken, the preceding glyph uses its advance before the inserted
    /// hyphen instead of its advance before the next source letter.
    package struct Hyphen: Sendable {
        package let after: Int
        package let precedingAdvanceSP: Int64
        package let glyph: Glyph

        package init(after: Int, precedingAdvanceSP: Int64, glyph: Glyph) {
            self.after = after
            self.precedingAdvanceSP = precedingAdvanceSP
            self.glyph = glyph
        }
    }

    package struct Line: Sendable {
        package let range: Range<Int>
        /// Material after the line end has been selected, before glue setting.
        package let naturalSP: Int64
        /// Set width before and after final paragraph fill, respectively.
        package let setSP: Int64
        package let advanceSP: Int64
        /// Relative to the left edge. Opening punctuation can protrude.
        package let glyphOriginsSP: [Int64]
        /// An inserted glyph lies outside the source range. It starts at
        /// setSP minus its advance. Source origins exclude this glyph.
        package let hyphen: Glyph?
        /// Break scores precede class-specific adjustment at shipout.
        package let badness: Int64
        package let demerits: Int64
    }

    package struct Paragraph: Sendable {
        package let profile: Profile
        package let pass: ParagraphBreaks.Pass
        package let lines: [Line]
    }

    package enum Failure: Error {
        case unsupportedText
        case invalidGlyph
        case outsideProfile
    }

    private enum Kind {
        case ordinary, open, close, comma, middle, stop, exclamation, latin
    }

    private struct Item {
        let kind: Kind
        let width: Int64
        let offset: Int64
        let before: Int64
        let widowEligible: Bool
        let letter: Bool

        init(_ c: Unicode.Scalar, _ glyph: Glyph, profile: Profile) throws {
            guard glyph.id != 0, (1...1_310_720).contains(glyph.advanceSP) else { throw Failure.invalidGlyph }
            let k: Kind
            var penalty: Int64 = 0
            var widow = false
            switch c {
            case "「", "『", "（": k = .open
            case "、": k = profile == .jlreq ? .comma : .close; penalty = 10_000
            case "」", "』", "）": k = .close; penalty = 10_000
            case "。": k = .stop; penalty = 10_000
            case "！", "？": k = .exclamation; penalty = 10_000
            case "・": k = .middle; penalty = 10_000; widow = true
            case "ー": k = .ordinary; penalty = 10_000; widow = true
            case "々": k = .ordinary; penalty = 10_000
            case "ぁ", "ぃ", "ぅ", "ぇ", "ぉ", "っ", "ゃ", "ゅ", "ょ", "ゎ",
                 "ァ", "ィ", "ゥ", "ェ", "ォ", "ッ", "ャ", "ュ", "ョ", "ヮ":
                k = .ordinary
                penalty = profile == .jlreq ? 10_000 : 150
                widow = true
            default:
                switch c.value {
                case 48...57, 65...90: k = .latin
                case 0x3041...0x3093, 0x30a2...0x30f3, 0x4e00...0x9fff: k = .ordinary; widow = true
                default: throw Failure.unsupportedText
                }
            }
            let em = profile.emSP
            guard k == .latin || glyph.advanceSP == em else { throw Failure.invalidGlyph }
            kind = k
            switch k {
            case .latin: width = glyph.advanceSP
            case .open, .close, .comma, .middle, .stop: width = em / 2
            default: width = em
            }
            switch k {
            case .open: offset = -em / 2
            case .middle: offset = -em / 4
            default: offset = 0
            }
            before = penalty
            widowEligible = widow
            letter = (65...90).contains(c.value)
        }

        func penalty(before next: Item, lastEligible: Bool) -> Int64 {
            if kind == .open || (kind == .latin && next.kind == .latin) { return 10_000 }
            return min(10_000, next.before + (lastEligible ? 500 : 0))
        }
    }

    private static func glue(_ width: Int64, _ plus: Int64, _ minus: Int64) -> TeXGlue {
        .init(widthSP: width, stretch: .init(amountSP: plus), shrink: .init(amountSP: minus))
    }

    /// LuaTeX-ja selects breaks with the original glue and can redistribute
    /// its elasticity afterward. Greater priority is consumed first.
    private struct Gap {
        let glue: TeXGlue
        let stretchPriority: Int
        let shrinkPriority: Int

        init(_ width: Int64 = 0, plus: Int64 = 0, minus: Int64 = 0, priority: (Int, Int) = (0, 0)) {
            glue = LuaJapaneseParagraph.glue(width, plus, minus)
            (stretchPriority, shrinkPriority) = priority
        }
    }

    // Adjacent, finite glues between the same two cells share one
    // cumulative rounding step at the next glyph. Combine their weights.
    private static func ujis(_ a: Kind, _ b: Kind) -> Gap {
        if a == .latin && b == .latin { return Gap() }
        let japanese = a != .latin && b != .latin
        let permitted = japanese || (a == .latin && (b == .ordinary || b == .open || b == .middle))
            || (b == .latin && (a == .ordinary || a == .close || a == .stop || a == .middle || a == .exclamation))
        let x: Kind = a == .latin ? .ordinary : a
        let y: Kind = b == .latin ? .ordinary : b
        let half = Profile.ltjsarticle.emSP / 2, quarter = half / 2
        func pair(_ width: Int64, _ minus: Int64, plus: Bool = false, shrink: Bool = false) -> Gap {
            Gap(width, plus: permitted && plus ? 60_605 : 0, minus: minus + (permitted && shrink ? 6_056 : 0))
        }
        switch (x, y) {
        case (.middle, .middle): return pair(half, half)
        case (.stop, .middle): return pair(half + quarter, quarter, plus: true)
        case (.exclamation, .middle): return pair(half + quarter, quarter)
        case (.middle, _), (_, .middle): return pair(quarter, quarter)
        case (.open, .close): return pair(0, 0, plus: true, shrink: true)
        case (.open, _): return pair(0, 0, shrink: true)
        case (.stop, .stop), (.stop, .close), (.ordinary, .ordinary):
            if japanese { return Gap(plus: 60_605, minus: 6_056) }
            return permitted ? Gap(163_840, plus: 98_300, minus: 39_320) : Gap()
        case (.close, .ordinary), (.close, .exclamation), (.stop, .ordinary),
             (.stop, .exclamation), (.exclamation, .ordinary), (_, .open):
            return pair(half, half, plus: true)
        default: return pair(0, 0, shrink: true)
        }
    }

    private static func jlreq(_ a: Item, _ b: Item) -> Gap {
        let s = a.kind, t = b.kind
        if s == .latin && t == .latin { return Gap() }
        let small = t == .ordinary && b.before > 0
        let q = Profile.jlreq.emSP / 4
        let mixed = Gap(q, plus: q, minus: q / 2, priority: (1, -3))
        let half = Gap(2 * q, plus: q, minus: 2 * q, priority: (-1, -2))
        let comma = Gap(2 * q, minus: 2 * q, priority: (0, -2))
        let middle = Gap(q, minus: q, priority: (0, -1))
        let flexibleMiddle = Gap(q, plus: q, minus: q, priority: (-1, -1))
        switch s {
        case .open: return t == .middle ? middle : Gap()
        case .close, .comma:
            switch t {
            case .close, .stop, .comma: return Gap()
            case .middle: return s == .comma ? Gap(3 * q, minus: 3 * q, priority: (0, -1)) : middle
            case .exclamation: return comma
            default: return small ? comma : half
            }
        case .stop:
            switch t {
            case .close, .stop, .comma: return Gap()
            case .middle: return Gap(3 * q, minus: q, priority: (0, -1))
            case .exclamation: return Gap(2 * q)
            default: return small ? Gap(2 * q) : Gap(2 * q, plus: q, priority: (-1, 0))
            }
        case .middle:
            switch t {
            case .middle: return Gap(2 * q, minus: 2 * q, priority: (0, -1))
            case .close, .stop, .comma, .exclamation: return middle
            default: return small ? middle : flexibleMiddle
            }
        case .exclamation:
            switch t {
            case .open: return half
            case .middle: return flexibleMiddle
            case .ordinary: return small ? Gap() : Gap(plus: q, priority: (-1, 0))
            case .latin: return mixed
            default: return Gap()
            }
        case .latin, .ordinary:
            switch t {
            case .open: return half
            case .close, .stop, .comma, .exclamation: return Gap()
            case .middle: return middle
            case .ordinary, .latin: return s == t ? Gap(plus: q) : mixed
            }
        }
    }

    private static func adjustment(_ gaps: ArraySlice<Gap>, _ shortfall: Int64) -> [TeXGlue] {
        let stretching = shortfall > 0
        func priority(_ g: Gap) -> Int { stretching ? g.stretchPriority : g.shrinkPriority }
        func weight(_ g: Gap) -> Int64 { stretching ? g.glue.stretch.amountSP : g.glue.shrink.amountSP }

        var pending = abs(shortfall)
        var weights = [Int: Int64]()
        for gap in gaps { weights[priority(gap), default: 0] += weight(gap) }
        for (level, capacity) in weights.sorted(by: { $0.key > $1.key }) where capacity > 0 {
            if capacity < pending {
                pending -= capacity
                continue
            }
            let scale = Double(pending) / Double(capacity)
            return gaps.map { gap in
                let rank = priority(gap)
                if rank > level { return gap.glue }
                // The adjust pass rounds each scaled weight in sp first.
                let value: Int64 = rank < level ? 0 : Int64(Double(weight(gap)) * scale + 0.5)
                return glue(gap.glue.widthSP, stretching ? value : 0, stretching ? 0 : value)
            }
        }
        return gaps.map(\.glue)
    }

    private static func supplement(_ kind: Kind, in profile: Profile) -> Int64 {
        guard profile == .jlreq else { return 0 }
        switch kind {
        case .comma, .close, .stop: return profile.emSP / 2
        case .middle: return profile.emSP / 4
        default: return 0
        }
    }

    /// LuaTeX 1.18 stores glue_set as a single-precision value.
    /// Shipout multiplies that stored value by the accumulated width
    /// and rounds the result once for each accumulated width.
    private struct ShipoutGlue {
        private let stretching: Bool
        private let order: Int
        private let factor: Double
        private var sum: Int64 = 0
        private var previous: Int64 = 0

        init(needed: Int64, flex: LineElasticity) {
            stretching = needed >= 0
            let part = flex.dominant(stretching: stretching)
            order = part.order
            let ratio = part.available > 0 ? Double(needed) / Double(part.available) : 0
            factor = Double(Float(order == 0 ? max(-1, ratio) : ratio))
        }

        mutating func width(_ glue: TeXGlue) -> Int64 {
            let part = stretching ? glue.stretch : glue.shrink
            guard part.order == order && part.amountSP != 0 else { return glue.widthSP }
            sum += part.amountSP
            // LuaTeX bounds the cumulative glue correction at shipout.
            // The complete line width can still exceed this bound.
            let movement = min(1_000_000_000, max(-1_000_000_000, Double(sum) * factor))
            let rounded = Int64(movement.rounded(.toNearestOrAwayFromZero))
            defer { previous = rounded }
            return glue.widthSP + rounded - previous
        }
    }

    private struct Choice {
        let end: Int
        let extra: Int64
        var hyphen: Glyph? = nil
    }

    /// A punctuation mark may end the line with or without a supplement.
    /// Insert a second breakpoint with that width. If neither is selected,
    /// cancel the extra at the next cell. At a break the extra segment and
    /// the next leading glue are both discarded from the new line.
    private static func breaks(_ chars: [Item], gaps: [Gap], profile: Profile, measure: Int64,
                               settings: LineBreakSettings, hyphens: [Hyphen]) throws -> (ParagraphBreaks, [Choice]) {
        let last = chars.lastIndex { $0.widowEligible }
        var items: [LineSegment] = []
        var ends: [Choice] = []
        var cut = 0
        var cancel: Int64 = 0
        for i in chars.indices {
            if i.isMultiple(of: 64) { try CompilationDeadline.check() }
            let end = i + 1
            let final = end == chars.count
            let cost = final ? 0 : chars[i].penalty(before: chars[end], lastEligible: end == last)
            let g = gaps[i].glue
            let leading = TeXGlue(widthSP: g.widthSP - cancel, stretch: g.stretch, shrink: g.shrink)
            if cut < hyphens.count && hyphens[cut].after == end {
                let h = hyphens[cut]
                guard !final, chars[i].letter, chars[end].letter else { throw Failure.outsideProfile }
                guard h.glyph.id != 0, (1...1_310_720).contains(h.glyph.advanceSP),
                      (1...1_310_720).contains(h.precedingAdvanceSP) else { throw Failure.invalidGlyph }
                let correction = h.precedingAdvanceSP + h.glyph.advanceSP - chars[i].width
                items.append(LineSegment(widthSP: chars[i].width, leading: leading, penalty: 50,
                                         hyphenWidthSP: correction, automaticHyphen: true))
                ends.append(Choice(end: end, extra: correction, hyphen: h.glyph))
                cut += 1
            } else {
                items.append(LineSegment(widthSP: chars[i].width, leading: leading, penalty: cost))
                ends.append(Choice(end: end, extra: 0))
            }
            cancel = final || cost >= 10_000 ? 0 : supplement(chars[i].kind, in: profile)
            if cancel > 0 {
                items.append(LineSegment(widthSP: cancel, penalty: cost, discardableAtLineStart: true))
                ends.append(Choice(end: end, extra: cancel))
            }
            guard items.count <= 8_192 else { throw Failure.outsideProfile }
        }
        guard cut == hyphens.count else { throw Failure.outsideProfile }
        return (try TeXLineBreaker.breakLines(items, measureSP: measure, settings: settings), ends)
    }

    /// The last line first uses paragraph fill. If it fits within the
    /// punctuation allowance, choose the lower absolute glue ratio, then
    /// the smaller adjustment and finally the smaller punctuation width.
    private static func finalEdge(available: Int64, allowance: Int64,
                                  gaps: ArraySlice<Gap>) -> (extra: Int64, fill: Bool) {
        guard allowance > 0, (0...allowance).contains(available) else { return (0, true) }
        if available == 0 { return (0, false) }
        if available == allowance { return (allowance, false) }
        let plus = gaps.reduce(Int64(0)) { $0 + $1.glue.stretch.amountSP }
        let minus = gaps.reduce(Int64(0)) { $0 + $1.glue.shrink.amountSP }
        let remove = allowance - available
        // After the adjustment pass removes the infinite final fill,
        // zero finite stretch yields an infinite ratio. For zero finite
        // shrink LuaTeX-ja uses a different denominator (0.1 sp).
        let a = plus > 0 ? Double(available) / Double(plus) : Double.infinity
        let b = Double(remove) / (minus > 0 ? Double(minus) : 0.1)
        return (b < a || (a == b && remove < available) ? allowance : 0, false)
    }

    // The 10 pt ltjsarticle format adds five exceptions to American English.
    private static let articleExceptions: [String: [Int]] = [
        "adobe": [3], "postscript": [4], "ghostscript": [5],
        "phenomenological": [3, 6, 7, 9, 12, 13], "manuscript": [3, 4]
    ]

    /// Find American English candidates in runs of ASCII capitals. The
    /// shaper takes a scalar count and returns the advance before the
    /// inserted hyphen and the hyphen glyph. Digits split words.
    package static func englishHyphens(in text: String, profile: Profile, uppercaseInitial: Bool = true,
                                       leftMinimum: Int = 2, rightMinimum: Int = 3,
                                       lowercaseCodes: [UInt8: UInt8] = [:], useExceptions: Bool = true,
                                       shape: (Int) throws -> (precedingAdvanceSP: Int64, glyph: Glyph)) throws -> [Hyphen] {
        try CompilationDeadline.check()
        guard !text.isEmpty, text.unicodeScalars.prefix(8_193).count <= 8_192,
              (1...63).contains(leftMinimum), (1...63).contains(rightMinimum),
              lowercaseCodes.allSatisfy({ (65...90).contains($0.key) && ($0.value == 0 || (97...122).contains($0.value)) })
        else { throw Failure.outsideProfile }
        var word: [UInt8] = []
        var output: [Hyphen] = []
        var count = 0
        func finish() throws {
            guard !word.isEmpty else { return }
            defer { word.removeAll(keepingCapacity: true) }
            guard word.count >= leftMinimum + rightMinimum else { return }
            let start = count - word.count
            let positions: [Int]
            if useExceptions, profile == .ltjsarticle,
               let extra = articleExceptions[String(decoding: word, as: UTF8.self)] {
                positions = extra
            } else {
                positions = try TeXHyphenator.americanEnglish.positions(
                    inLuaWord: word, left: leftMinimum, right: rightMinimum, useExceptions: useExceptions)
            }
            for offset in positions {
                try CompilationDeadline.check()
                let after = start + offset
                let (advance, glyph) = try shape(after)
                guard glyph.id != 0, (1...1_310_720).contains(glyph.advanceSP),
                      (1...1_310_720).contains(advance) else { throw Failure.invalidGlyph }
                output.append(Hyphen(after: after, precedingAdvanceSP: advance, glyph: glyph))
            }
        }
        for scalar in text.unicodeScalars {
            if count.isMultiple(of: 64) { try CompilationDeadline.check() }
            if uppercaseInitial, let byte = UInt8(exactly: scalar.value), (65...90).contains(byte),
               lowercaseCodes[byte] != 0 {
                word.append(lowercaseCodes[byte] ?? byte + 32)
            } else { try finish() }
            count += 1
        }
        try finish()
        try CompilationDeadline.check()
        return output
    }

    /// Candidates must be strictly increasing. A first-pass solution does
    /// not use them. The caller supplies any language and font decisions.
    package static func layout(_ text: String, glyphs: [Glyph], measureSP: Int64,
                               profile: Profile, hyphens: [Hyphen] = []) throws -> Paragraph {
        try CompilationDeadline.check()
        guard (1...8_192).contains(glyphs.count), hyphens.count < glyphs.count,
              (1...1_073_741_823).contains(measureSP) else { throw Failure.outsideProfile }
        var chars: [Item] = []
        var gaps: [Gap] = []
        var scalars = text.unicodeScalars.makeIterator()
        for glyph in glyphs {
            if chars.count.isMultiple(of: 64) { try CompilationDeadline.check() }
            guard let c = scalars.next() else { throw Failure.outsideProfile }
            let item = try Item(c, glyph, profile: profile)
            if let previous = chars.last {
                gaps.append(profile == .jlreq ? jlreq(previous, item) : ujis(previous.kind, item.kind))
            } else {
                gaps.append(Gap())
            }
            chars.append(item)
        }
        guard scalars.next() == nil else { throw Failure.outsideProfile }
        var settings = LineBreakSettings()
        settings.emergencyStretchSP = 3 * profile.emSP
        let (result, ends) = try breaks(chars, gaps: gaps, profile: profile, measure: measureSP,
                                        settings: settings, hyphens: hyphens)
        var start = 0
        var lines: [Line] = []
        for line in result.lines {
            try CompilationDeadline.check()
            let choice = ends[line.end - 1]
            // At tight measures TeX can choose *both* breaks around a
            // discardable punctuation kern. Its line is empty at shipout.
            if choice.end == start {
                lines.append(.init(range: start..<start, naturalSP: 0, setSP: 0, advanceSP: 0,
                                   glyphOriginsSP: [], hyphen: nil, badness: line.badness, demerits: line.totalDemerits))
                continue
            }
            let span = start..<choice.end
            let inside = gaps[(start + 1)..<choice.end]
            var natural = span.reduce(Int64(0)) { $0 + chars[$1].width }
            natural += inside.reduce(Int64(0)) { $0 + $1.glue.widthSP }
            var extra = choice.extra
            var fill = false
            if choice.end == chars.count {
                (extra, fill) = finalEdge(available: measureSP - natural,
                                          allowance: supplement(chars[choice.end - 1].kind, in: profile),
                                          gaps: inside)
            }
            natural += extra
            let shortfall = measureSP - natural
            let adjust = profile == .jlreq && (!fill || shortfall < 0) && shortfall != 0
            let adjusted = adjust ? adjustment(inside, shortfall) : inside.map(\.glue)
            var flex = LineElasticity()
            for g in adjusted { flex.add(g) }
            if fill { flex.add(settings.lastLineFill) }
            var output = ShipoutGlue(needed: shortfall, flex: flex)
            var origins: [Int64] = []
            var x: Int64 = 0
            for i in span {
                if (i - start).isMultiple(of: 64) { try CompilationDeadline.check() }
                if i > start { x += output.width(adjusted[i - start - 1]) }
                origins.append(x + chars[i].offset)
                x += chars[i].width
            }
            x += extra
            let advance = x + (fill ? output.width(settings.lastLineFill) : 0)
            lines.append(.init(range: span, naturalSP: natural, setSP: x, advanceSP: advance,
                               glyphOriginsSP: origins, hyphen: choice.hyphen,
                               badness: line.badness, demerits: line.totalDemerits))
            start = choice.end
        }
        try CompilationDeadline.check()
        return Paragraph(profile: profile, pass: result.pass, lines: lines)
    }
}

extension LuaJapaneseParagraph {
    /// A4 body coordinates in sp from the lower-left corner. The first
    /// baseline uses the top skip, subsequent lines the baseline skip.
    package struct Body {
        package struct Baseline: Sendable {
            package let page: Int, xSP: Int64, ySP: Int64
        }

        private let profile: Profile
        private let left, top, lowerEdge, skip: Int64
        private var page = 1
        private var last: Int64?

        package init(_ profile: Profile) {
            self.profile = profile
            let origin: Int64 = 4_736_286
            let height: Int64 = 55_380_990
            switch profile {
            case .ltjsarticle:
                left = origin - 4_638
                let upper = height - origin - 311_002 - 1_310_720 - 1_028_708
                top = upper - 836_310
                lowerEdge = upper - 41_737_328
                skip = 1_048_576
            case .jlreq:
                left = origin + 424_928
                let upper = height - origin - 606_430 - 655_360 - 1_232_077
                top = upper - 655_360
                lowerEdge = upper - 40_763_399
                skip = 1_114_112
            }
        }

        /// An optional interparagraph gap is discardable vertical space, in sp.
        package mutating func place(_ paragraph: Paragraph, newPage: Bool = false,
                                    gap: Int64 = 0) throws -> [Baseline] {
            try CompilationDeadline.check()
            guard profile == paragraph.profile, (0...1_073_741_823).contains(gap),
                  page < Int.max - paragraph.lines.count else { throw Failure.outsideProfile }
            // Commit the page cursor only after every baseline has been placed.
            // A cancellation must allow the caller to retry the same paragraph.
            var page = self.page
            var last = self.last
            if newPage && last != nil {
                page += 1
                last = nil
            }
            // Plain vertical glue is discarded at a page head, including
            // the first page and the page after an explicit break.
            var space: Int64 = last == nil ? 0 : gap
            var output: [Baseline] = []
            for i in paragraph.lines.indices {
                if i.isMultiple(of: 64) { try CompilationDeadline.check() }
                var y = (last.map { $0 - skip } ?? top) - space
                space = 0
                if y < lowerEdge {
                    y = top
                    page += 1
                }
                output.append(.init(page: page, xSP: left, ySP: y))
                last = y
            }
            try CompilationDeadline.check()
            self.page = page
            self.last = last
            return output
        }
    }
}
