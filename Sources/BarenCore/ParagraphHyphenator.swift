import BarenParagraph

/// Exception tables and per-face hyphenation policy travel together when
/// the page builder opens a nested layout. A word keeps its own language
/// and minima, even if the paragraph ends in a different language.
struct ParagraphHyphenator: Sendable {
    enum Pass {
        case exceptionsOnly
        case withPatterns
    }

    private var exceptions: [Int: [String: [Int]]] = [:]
    private var nonhyphenatingFonts: Set<TextFace> = []

    mutating func merge(_ updates: [String: [Int]], language: Int) {
        exceptions[language, default: [:]].merge(updates) { _, replacement in replacement }
    }

    mutating func setHyphenation(_ allowed: Bool, for face: TextFace) {
        if allowed { nonhyphenatingFonts.remove(face) } else { nonhyphenatingFonts.insert(face) }
    }

    func allowsHyphenation(in face: TextFace) -> Bool {
        !nonhyphenatingFonts.contains(face)
    }

    private func positions(in name: String, count: Int, language: ParagraphWord.Language, pass: Pass) -> [Int] {
        // An explicit empty entry also overrides the built-in patterns.
        // The exception scanner stores codes 1...255. Swift String equality
        // can match those keys with a different number of Unicode scalars
        // after a wide lowercase mapping. Their offsets cannot be reused.
        if let explicit = exceptions[language.id]?[name],
           name.unicodeScalars.allSatisfy({ $0.value <= 255 }) {
            return explicit.filter { $0 >= language.leftMinimum && $0 + language.rightMinimum <= count }
        }
        guard pass == .withPatterns, count >= language.leftMinimum + language.rightMinimum else { return [] }
        let patterns: TeXHyphenator
        switch language.id {
        case 0: patterns = .americanEnglish
        case 1: patterns = .italian
        default: return []
        }
        return patterns.positions(in: name, leftMinimum: language.leftMinimum, rightMinimum: language.rightMinimum)
    }

    private struct CollectedWord {
        let prefix: ParagraphWord
        let suffix: ArraySlice<Fragment>
        let trailingAdjustments: [Fragment]
        let separatesPunctuation: Bool
    }

    private func letterRange(in bytes: [UInt8], lower: (UInt8) -> Int) -> Range<Int> {
        let start = bytes.firstIndex { lower($0) != 0 } ?? bytes.count
        return start..<bytes[start...].prefix { lower($0) != 0 }.endIndex
    }

    private func collect(_ unsplit: ParagraphWord, profile: BarenFontProfile,
                         lower: (UInt8) -> Int) -> CollectedWord {
        // Adjustments after a letter run do not suppress its hyphenation,
        // even when punctuation follows. They stay on the final piece's
        // line. Preserve a shaping boundary before that punctuation.
        var original = unsplit
        var trailingAdjustments: [Fragment] = []
        var separatesPunctuation = false
        if original.fragments.contains(where: { $0.verticalAdjustment != nil }) {
            let bytes = original.fragments.flatMap { Array($0.text.utf8) }
            let letters = letterRange(in: bytes, lower: lower).upperBound
            var offset = 0
            var cutsLetters = false
            for fragment in original.fragments {
                if fragment.verticalAdjustment != nil {
                    cutsLetters = cutsLetters || offset < letters
                    separatesPunctuation = separatesPunctuation || offset == letters
                }
                offset += fragment.text.utf8.count
            }
            if !cutsLetters {
                trailingAdjustments = original.fragments.filter { $0.verticalAdjustment != nil }
                original.fragments.removeAll { $0.verticalAdjustment != nil }
            }
        }
        // TeX stops collecting letters at an explicit kern or a change
        // of font instance. Later character nodes can still follow a
        // hyphenatable prefix. Keep them in their own fonts.
        var suffixAfterLetters = ArraySlice<Fragment>()
        if profile == .computerModern, original.fragments.count > 1, trailingAdjustments.isEmpty,
           let head = original.fragments.first,
           let boundary = original.fragments.firstIndex(where: {
               $0.explicitKern || $0.font != head.font || $0.size != head.size
           }), boundary > 0,
           original.fragments[boundary...].allSatisfy({ fragment in
               fragment.explicitKern || (!fragment.text.isEmpty && fragment.encodedGlyph == nil
                   && fragment.text.utf8.allSatisfy { $0 < 128 })
           }) {
            suffixAfterLetters = original.fragments[boundary...]
            original.fragments.removeSubrange(boundary...)
        }
        return CollectedWord(prefix: original, suffix: suffixAfterLetters, trailingAdjustments: trailingAdjustments,
                             separatesPunctuation: separatesPunctuation)
    }

    // Only words following real interword glue enter TeX's automatic
    // hyphenation pass. Explicit discretionary breaks remain independent.
    func splitting(_ words: [ParagraphWord], pass: Pass, parameters: ParagraphParameters,
                   textFaces: LayoutTextMetrics) throws -> [ParagraphWord] {
        if pass == .exceptionsOnly && exceptions.isEmpty { return words }
        var resulting: [ParagraphWord] = []
        func lower(_ byte: UInt8) -> Int {
            parameters.lowercaseCodes[Int(byte)] ?? EngineJob.defaultCaseCode(Int(byte), upper: false)
        }
        for unsplit in words {
            // pdfTeX passes whatsits before the first letter after glue. A
            // link boundary is not a letter or a discretionary replacement.
            // Leave it before the first piece, never on a continuation.
            func linkBoundary(_ fragment: Fragment) -> Bool {
                guard case .pdfLink = fragment.mark else { return false }
                return fragment.width == 0 && fragment.text.isEmpty
            }
            let boundaries = unsplit.fragments.prefix(while: linkBoundary)
            var spelling = unsplit
            if !boundaries.isEmpty { spelling.fragments.removeFirst(boundaries.count) }
            // A whatsit after the word also permits hyphenation. Keep
            // trailing boundaries outside spelling and ligature repair.
            var trailing = ArraySlice<Fragment>()
            if let last = spelling.fragments.last, linkBoundary(last) {
                let end = spelling.fragments.lastIndex { !linkBoundary($0) }.map { $0 + 1 } ?? 0
                trailing = spelling.fragments[end...]
                spelling.fragments.removeSubrange(end...)
            }
            let collected = collect(spelling, profile: textFaces.profile, lower: lower)
            let original = collected.prefix
            guard (original.hasLeadingInterwordGlue || original.gapBefore > 0 || !original.additionalLeading.isEmpty),
                  original.hyphenAtBreak == nil, original.discretionary == nil,
                  original.breakPenalty == 0 || original.endsWithExplicitPenalty,
                  original.packedSpans.isEmpty,
                  let first = original.fragments.first, !first.text.isEmpty, allowsHyphenation(in: first.font),
                  original.fragments.allSatisfy({ !$0.text.isEmpty && $0.font == first.font && $0.size == first.size
                      && $0.text.unicodeScalars.allSatisfy { $0.value < 128 } }),
                  original.fragments.reduce(0, { $0 + $1.text.utf8.count }) <= 128 else {
                resulting.append(unsplit)
                continue
            }
            let bytes = original.fragments.flatMap { Array($0.text.utf8) }
            // TeX skips nonletters after glue before looking for the
            // first word. Keep those glyphs in the first piece, including
            // a leading quote ligature, outside the pattern and minima.
            let letters = letterRange(in: bytes, lower: lower)
            let alphabetic = bytes[letters]
            let language = original.language
            guard let initial = alphabetic.first, alphabetic.count <= 63,
                  parameters.uppercaseHyphenation > 0 || lower(initial) == Int(initial) else {
                resulting.append(unsplit)
                continue
            }
            let name = String(String.UnicodeScalarView(alphabetic.compactMap { Unicode.Scalar(lower($0)) }))
            let offsets = positions(in: name, count: alphabetic.count, language: language, pass: pass)
            var cuts = Set(offsets.map { letters.lowerBound + $0 })
            let stock = try textFaces.profile == .computerModern ? StockTextFace.select(first.font, at: first.size) : nil
            if let stock, !cuts.isEmpty,
               original.fragments.allSatisfy({ isSameLink($0.link, first.link) && $0.role == first.role
                   && $0.shiftedBaselineSP == first.shiftedBaselineSP }) {
                // Groups do not survive as TeX list nodes. On a hyphenating
                // pass their same-font letters are reconstructed together,
                // including ligatures that cross the former group boundary.
                let reconstructed = reconstitutedHyphenationWord(original, letters: letters,
                                                                  separatesPunctuation: collected.separatesPunctuation)
                var pieces = try stockDiscretionaries(reconstructed, bytes: bytes, positions: cuts.sorted(), face: stock)
                if !pieces.isEmpty {
                    if !boundaries.isEmpty { pieces[0].fragments.insert(contentsOf: boundaries, at: 0) }
                    pieces[pieces.count - 1].fragments += collected.trailingAdjustments
                    if !collected.suffix.isEmpty {
                        try appendHyphenationSuffix(collected.suffix, to: &pieces[pieces.count - 1])
                    }
                    if !trailing.isEmpty { pieces[pieces.count - 1].fragments += trailing }
                }
                guard resulting.count + pieces.count <= 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
                resulting.append(contentsOf: pieces)
                continue
            }
            guard collected.suffix.isEmpty else { resulting.append(unsplit); continue }
            if let stock, !cuts.isEmpty {
                let text = String(decoding: bytes, as: UTF8.self)
                let full = try stock.shape(text, at: first.size).glyphs
                var boundary = 0
                var allowed = Set<Int>()
                for glyph in full {
                    boundary += glyph.text.utf8.count
                    if glyph.kernAfter == 0 { allowed.insert(boundary) }
                }
                cuts.formIntersection(allowed)
            }
            guard !cuts.isEmpty else { resulting.append(unsplit); continue }
            let selected = try textFaces.scaled(first.font, at: first.size)
            let firstPiece = resulting.count
            try appendPieces(collected, cuts: cuts, stock: stock, selected: selected, to: &resulting)
            if !boundaries.isEmpty { resulting[firstPiece].fragments.insert(contentsOf: boundaries, at: 0) }
            if !trailing.isEmpty { resulting[resulting.count - 1].fragments += trailing }
        }
        guard resulting.count <= 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
        return resulting
    }

    // Retain fragment boundaries when adjacent text carries different links
    // or roles. Only the last piece receives the original trailing penalty.
    private func appendPieces(_ collected: CollectedWord, cuts: Set<Int>, stock: StockTextFace?,
                              selected: ScaledTextFace, to resulting: inout [ParagraphWord]) throws {
        let original = collected.prefix
        guard let hyphen = selected.glyphs[45 - 32] else { throw BarenError("Missing discretionary hyphen") }
        var piece = ParagraphWord(additionalLeading: original.additionalLeading, gapBefore: original.gapBefore,
                                  gapStretch: original.gapStretch, gapShrink: original.gapShrink)
        var offset = 0
        for fragment in original.fragments {
            var slice = fragment
            slice.text = ""; slice.width = 0; slice.stockTail = nil
            for byte in fragment.text.utf8 {
                guard (32...126).contains(byte), let glyph = selected.glyphs[Int(byte) - 32] else {
                    throw BarenError("Unsupported glyph in a hyphenation exception")
                }
                slice.text.unicodeScalars.append(Unicode.Scalar(byte))
                let advance = try stock?.measure(String(Unicode.Scalar(byte)), at: selected.size, tail: &slice.stockTail) ?? glyph.width
                slice.width += advance
                piece.width += advance
                piece.height = max(piece.height, glyph.height)
                piece.depth = max(piece.depth, glyph.depth)
                offset += 1
                if cuts.contains(offset) {
                    piece.fragments.append(slice)
                    piece.hyphenAtBreak = Fragment(role: fragment.role, font: fragment.font, text: "-", source: fragment.source,
                                                   link: fragment.link, size: fragment.size, width: hyphen.width)
                    piece.isAutomaticHyphen = true
                    resulting.append(piece)
                    guard resulting.count < 8192 else { throw BarenError("Paragraph exceeds 8192 breakpoints") }
                    piece = ParagraphWord()
                    slice.text = ""; slice.width = 0; slice.stockTail = nil
                }
            }
            if !slice.text.isEmpty {
                if let stock, let tail = slice.stockTail {
                    let kern = try stock.rightBoundaryKern(after: tail.slot, at: selected.size)
                    slice.width += kern
                    piece.width += kern
                }
                piece.fragments.append(slice)
            }
        }
        piece.fragments += collected.trailingAdjustments
        piece.retainTrailingBreak(from: original, isFinalPiece: true)
        resulting.append(piece)
    }

    // This suffix is present in both the broken and unbroken alternatives,
    // always on the last piece. Its width cancels in the suffix correction.
    private func appendHyphenationSuffix(_ suffix: ArraySlice<Fragment>, to piece: inout ParagraphWord) throws {
        for fragment in suffix {
            piece.fragments.append(fragment)
            piece.width += fragment.width
            if let width = piece.prefixWidth { piece.prefixWidth = width + fragment.width }
            guard !fragment.text.isEmpty else { continue }
            let face = try StockTextFace.select(fragment.font, at: fragment.size)
            for glyph in try face.shape(fragment.text, at: fragment.size).glyphs {
                let height = face.metrics.height(of: glyph.slot, at: fragment.size) ?? 0
                let depth = face.metrics.depth(of: glyph.slot, at: fragment.size) ?? 0
                piece.height = max(piece.height, height - fragment.shiftedBaselineSP)
                piece.depth = max(piece.depth, depth + fragment.shiftedBaselineSP)
            }
        }
    }

    private func reconstitutedHyphenationWord(_ original: ParagraphWord, letters: Range<Int>,
                                            separatesPunctuation: Bool = false) -> ParagraphWord {
        guard original.fragments.count > 1 else { return original }
        var result = original
        // Keep complete punctuation fragments separate. A group between
        // two backticks must not create a ligature when the word is rebuilt.
        var start = 0
        var leading = 0
        while leading + original.fragments[start].text.utf8.count <= letters.lowerBound {
            leading += original.fragments[start].text.utf8.count
            start += 1
        }
        var joined = original.fragments[start]
        joined.text = ""
        joined.origins = []
        joined.stockTail = nil
        joined.needsStockMeasurement = false
        var offset = 0
        var count = 0
        for fragment in original.fragments.dropFirst(start) {
            // TeX also uses the following glyph as right-hand lig/kern
            // context. If the letters end exactly at a group boundary,
            // retain the next original run with them (e.g. staff{'}).
            // Stop before any later punctuation boundary so ' {} ' never
            // becomes a double-quote ligature as a side effect.
            guard offset + leading <= letters.upperBound else { break }
            if separatesPunctuation, count > 0, offset + leading == letters.upperBound { break }
            if offset > 0 { joined.origins.append((offset: offset, point: fragment.source)) }
            joined.origins += fragment.origins.map { (offset: offset + $0.offset, point: $0.point) }
            joined.text += fragment.text
            offset += fragment.text.utf8.count
            count += 1
        }
        // Keep later punctuation boundaries outside the right-hand context:
        // efficient'{}' still contains two separate quotation glyphs.
        result.fragments.replaceSubrange(start..<(start + count), with: [joined])
        return result
    }

    /// The unbroken spelling, the spelling before a hyphen, and the spelling
    /// starting on the next line can have different physical glyphs. Use the
    /// TFM to measure each alternative, including two cuts within one word.
    private func stockDiscretionaries(_ original: ParagraphWord, bytes: [UInt8], positions: [Int],
                                      face: StockTextFace) throws -> [ParagraphWord] {
        let source = original.fragments[0]
        let stops = [0] + positions + [bytes.count]
        func fragments(_ a: Int, _ b: Int, hyphen: Bool = false) throws -> [Fragment] {
            var result: [Fragment] = []
            var offset = 0
            for originalFragment in original.fragments {
                let text = Array(originalFragment.text.utf8)
                let start = max(stops[a] - offset, 0)
                let end = min(stops[b] - offset, text.count)
                if start < end {
                    var part = originalFragment
                    part.text = String(decoding: text[start..<end], as: UTF8.self)
                    part.source = originalFragment.origin(at: start)
                    part.origins = originalFragment.origins.filter { start < $0.offset && $0.offset < end }
                        .map { (offset: $0.offset - start, point: $0.point) }
                    part.stockTail = nil
                    part.needsStockMeasurement = false
                    result.append(part)
                }
                offset += text.count
            }
            if hyphen, !result.isEmpty { result[result.count - 1].text += "-" }
            for index in result.indices {
                // Preserve suffix boundaries and their TFM boundary kerns.
                result[index].width = try face.shape(result[index].text, at: source.size).width
            }
            return result
        }
        func width(_ a: Int, _ b: Int, hyphen: Bool = false) throws -> Int64 {
            // Ordinary words and reconstructed letter runs share the common
            // one-fragment path. Avoid allocating source maps for every width
            // candidate in the paragraph breaker's quadratic alternatives.
            if original.fragments.count == 1 {
                var text = String(decoding: bytes[stops[a]..<stops[b]], as: UTF8.self)
                if hyphen { text += "-" }
                return try face.shape(text, at: source.size).width
            }
            return try fragments(a, b, hyphen: hyphen).reduce(0) { $0 + $1.width }
        }
        let prefix = try stops.indices.map { try width(0, $0) }
        let last = stops.count-1
        let before = try stops.indices.map { i in
            try i > 0 && i < last ? width(0, i, hyphen: true) - prefix[i] : 0
        }
        var pieces: [ParagraphWord] = []
        for i in 0..<last {
            var part = i == 0 ? original : ParagraphWord()
            part.retainTrailingBreak(from: original, isFinalPiece: i + 1 == last)
            part.fragments = try fragments(i, i+1)
            part.width = part.fragments.reduce(0) { $0 + $1.width }
            part.prefixWidth = prefix[i+1]-prefix[i]
            if i > 0 {
                let suffix = try width(i, last) - (prefix[last]-prefix[i])
                var interior: [Int64] = []
                for e in (i+1)..<last {
                    interior.append(try width(i, e, hyphen: true) - (prefix[e]-prefix[i]) - before[e])
                }
                if suffix != 0 || interior.contains(where: { $0 != 0 }) {
                    part.discretionaryStart = DiscretionaryStartWidths(suffixCorrectionSP: suffix, interiorCorrectionsSP: interior)
                }
            }
            let shaped = try part.fragments.flatMap { try face.shape($0.text, at: source.size).glyphs }
            part.height = shaped.compactMap { face.metrics.height(of: $0.slot, at: source.size) }.max() ?? 0
            part.depth = shaped.compactMap { face.metrics.depth(of: $0.slot, at: source.size) }.max() ?? 0
            if i+1 < last {
                var hyphen = part.fragments.last!
                hyphen.text = "-"
                hyphen.width = try face.shape("-", at: source.size).width
                part.hyphenAtBreak = hyphen
                part.hyphenAdjustment = before[i+1]
                part.isAutomaticHyphen = true
            }
            pieces.append(part)
        }
        return pieces
    }
}
