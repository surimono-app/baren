// LaTeX-derived definitions are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
import BarenParagraph

/// Physical OT1 accent and base character selected by LaTeX's text commands.
package struct OT1TextAccent: Sendable {
    let mark: UInt8
    let base: UInt8?
    let combining: String
    let baseText: String
    var stockComposites = true
    var cork = false
    struct RaisedComma: Sendable {
        let face: BarenFontFace
        let size: Int64
    }
    var raisedComma: RaisedComma? = nil

    static let commands: [String: (slot: UInt8, combining: String)] = [
        "\"": (127, "\u{0308}"), "'": (19, "\u{0301}"), ".": (95, "\u{0307}"), "=": (22, "\u{0304}"),
        "^": (94, "\u{0302}"), "`": (18, "\u{0300}"), "~": (126, "\u{0303}"), "H": (125, "\u{030B}"),
        "u": (21, "\u{0306}"), "v": (20, "\u{030C}"), "r": (23, "\u{030A}"), "c": (24, "\u{0327}")
    ]
    static let symbols: [String: (slot: UInt8, text: String)] = [
        "i": (16, "ı"), "j": (17, "ȷ"), "ss": (25, "ß"), "ae": (26, "æ"), "oe": (27, "œ"),
        "o": (28, "ø"), "AE": (29, "Æ"), "OE": (30, "Œ"), "O": (31, "Ø")
    ]

    func glyph(face: BarenFontFace, at size: Int64) throws -> EncodedTextGlyph {
        if case .dvips = face { throw BarenError("OT1 accents cannot use a DvipsEncoding font") }
        guard !FontAwesomeFree.names.contains(face.rawValue) else {
            throw BarenError("OT1 accents cannot use a Font Awesome font")
        }
        guard face != TXTextRing.face else { throw BarenError("OT1 accents cannot use a TX symbol font") }
        if case .computerModern(let name) = face, StockTextFace.amsTextNames.contains(name) {
            throw BarenError("OT1 accent or symbol cannot use an AMSa font")
        }
        if case .computerModern(let name) = face, EulerRomanText.names.contains(name) {
            throw BarenError("OT1 accent or symbol cannot use an Euler Roman font")
        }
        if face.isCork != cork {
            throw BarenError("OT1 accent or symbol cannot use a T1 font")
        }
        if case .latinModern(let name) = face, !name.hasPrefix("rm-") {
            throw BarenError("Text accents require an OT1 font")
        }
        let font = try StockTextFace.select(face, at: size)
        func glyph(_ slot: UInt8, _ text: String) throws -> EncodedTextGlyph {
            if cork, let missing = CorkText.missingVirtualGlyph(slot, in: font.name) {
                throw BarenError("Original PSNFSS virtual font has no glyph: " + missing)
            }
            guard let w = font.metrics.width(of: slot, at: size),
                  let h = font.metrics.height(of: slot, at: size),
                  let d = font.metrics.depth(of: slot, at: size) else {
                throw BarenError("OT1 slot \(slot) missing in " + font.name)
            }
            return EncodedTextGlyph(font: font.name, slot: slot, text: text, width: w, height: h, depth: d,
                ot1ItalicCorrection: font.metrics.italicCorrection(of: slot, at: size))
        }
        // TeX's centered glue rounds negative halves toward zero, unlike
        // Swift's default floating-point rounding away from zero.
        func centered(_ difference: Int64) -> Int64 {
            difference / 2 + (difference > 0 && difference % 2 != 0 ? 1 : 0)
        }
        guard let base else {
            var plain = try glyph(mark, baseText)
            if stockComposites && mark == 24 {
                return EncodedTextGlyph(font: plain.font, slot: mark, text: plain.text, width: 0,
                    height: 0, depth: plain.depth, originX: centered(-plain.width), paintWidth: plain.width,
                    spaceFactorMode: .reset)
            }
            if cork { plain.spaceFactorMode = .reset }
            return plain
        }
        if stockComposites && mark == 95 && (base == 16 || base == 105) { return try glyph(105, "i") }
        let markGlyph = try glyph(mark, "")
        let baseGlyph = try glyph(base, baseText + combining)
        guard let xHeight = font.metrics.xHeight(at: size) else { throw BarenError("Missing OT1 x-height") }
        if stockComposites && mark == 24 {
            if base == 103 {
                guard let raisedComma else { throw BarenError("OT1 cedilla on g requires its NFSS comma-above font") }
                let small = try StockTextFace.select(raisedComma.face, at: raisedComma.size)
                guard let width = small.metrics.width(of: 96, at: raisedComma.size),
                      let height = small.metrics.height(of: 96, at: raisedComma.size),
                      let depth = small.metrics.depth(of: 96, at: raisedComma.size) else {
                    throw BarenError("OT1 comma-above glyph is unavailable")
                }
                // latex.ltx raises a scriptscript-sized backquote by .7ex.
                let raise = xHeight * 45_875 / 65_536
                return EncodedTextGlyph(font: font.name, slot: base, text: baseGlyph.text, width: baseGlyph.width,
                    height: max(baseGlyph.height, height + raise), depth: max(baseGlyph.depth, depth - raise),
                    overprint: .init(slot: 96, x: centered(baseGlyph.width - width), y: -raise, width: width,
                                     font: small.name, size: raisedComma.size), spaceFactorMode: .reset)
            }
            // The ordinary branch is an accent only at exactly 1ex height.
            // Otherwise ooalign paints the base before a centered cedilla;
            // both glyphs retain the same baseline, including uppercase.
            let offset = baseGlyph.height == xHeight
                ? Int64((Double(baseGlyph.width - markGlyph.width) / 2).rounded())
                : centered(baseGlyph.width - markGlyph.width)
            // In ooalign the cedilla is the final row of a vtop, so its
            // depth replaces that of a descending base such as j or Q.
            let depth = baseGlyph.height == xHeight ? max(baseGlyph.depth, markGlyph.depth) : markGlyph.depth
            return EncodedTextGlyph(font: font.name, slot: base, text: baseGlyph.text, width: baseGlyph.width,
                height: baseGlyph.height, depth: depth,
                overprint: .init(slot: mark, x: offset, y: 0,
                                 width: markGlyph.width, afterBase: baseGlyph.height != xHeight),
                ot1ItalicCorrection: baseGlyph.height == xHeight ? baseGlyph.ot1ItalicCorrection : nil,
                spaceFactorMode: .reset)
        }
        let horizontal: Int64, vertical: Int64
        if stockComposites && mark == 23 && base == 65 {
            // OT1 declares a separate composite for ring over A: an rlap with
            // a raised ring. .67 is scanned as a 16-bit TeX fraction first.
            guard let exclamationHeight = font.metrics.height(of: 33, at: size) else { throw BarenError("Missing OT1 exclamation glyph") }
            horizontal = 0
            vertical = -((exclamationHeight - xHeight) * 43_909 / 65_536)
        } else {
            vertical = xHeight - baseGlyph.height
            let slant = Double(font.metrics.slantSP) / 65_536
            horizontal = Int64((Double(baseGlyph.width - markGlyph.width) / 2 - Double(vertical) * slant).rounded())
        }
        return EncodedTextGlyph(font: font.name, slot: base, text: baseGlyph.text, width: baseGlyph.width,
            height: max(baseGlyph.height, markGlyph.height - vertical), depth: max(baseGlyph.depth, markGlyph.depth + vertical),
            overprint: .init(slot: mark, x: horizontal, y: vertical, width: markGlyph.width),
            ot1ItalicCorrection: baseGlyph.ot1ItalicCorrection,
            followingKernSlot: stockComposites && mark == 23 && base == 65 ? base : nil,
            spaceFactorMode: cork ? .accentBase : .character)
    }
}

extension EngineJob {
    func writeOT1Accent(_ name: String, mark: UInt8, combining: String, at point: SourcePoint, stockComposites: Bool = true) throws {
        guard !state.font.face.isCork else { throw fail("OT1 accent or symbol cannot use a T1 font", at: point) }
        if case .computerModern(let name) = state.font.face, EulerRomanText.names.contains(name) {
            throw fail("OT1 accent or symbol cannot use an Euler Roman font", at: point)
        }
        let argument = try expandList(argument())
        let base: UInt8?
        let text: String
        if argument.isEmpty {
            base = nil
            text = ["\"": "¨", "'": "´", ".": "˙", "=": "¯", "^": "ˆ", "`": "`", "~": "˜", "H": "˝",
                    "u": "˘", "v": "ˇ", "r": "˚", "c": "¸"][name]!
        } else {
            guard argument.count == 1 else { throw fail("OT1 accent requires one character") }
            let token = argument[0]
            if let name = primitiveName(token), let symbol = OT1TextAccent.symbols[name] {
                base = symbol.slot
                text = base == 16 ? "i" : (base == 17 ? "j" : symbol.text)
            } else if case let .character(c, category) = token.symbol, [11, 12].contains(category),
                      (33...126).contains(c.value) {
                base = stockComposites && c == "i" && ["`", "'", "^", "\""].contains(name) ? 16 : UInt8(c.value)
                text = String(c)
            } else {
                throw EngineDiagnostic(point: token.point, reason: "Expected an OT1 accent base character")
            }
        }
        // OT1's dot-over-i composite is the ordinary character i, so it
        // can join an adjacent f into a ligature. A real accent node cannot.
        if stockComposites, mark == 95, base == 16 || base == 105 {
            try writeScalar("i", at: point)
            return
        }
        var accent = OT1TextAccent(mark: mark, base: base, combining: combining, baseText: text,
                                  stockComposites: stockComposites)
        if stockComposites && mark == 24 {
            try checkAccentParagraphHook(at: point)
            guard state.tokenLists[Self.everyHBoxRegister]?.isEmpty != false else {
                throw fail("OT1 cedilla with a nonempty everyhbox is unsupported", at: point)
            }
            guard afterAssignmentToken == nil else {
                throw fail("OT1 cedilla with a pending afterassignment is unsupported", at: point)
            }
        }
        if stockComposites && mark == 24 && base != 103 {
            let font = try selectedTextFont()
            guard let xHeight = font.metrics.xHeight(at: font.size) else { throw fail("Missing OT1 x-height", at: point) }
            let baseHeight = base.flatMap { font.metrics.height(of: $0, at: font.size) } ?? 0
            guard state.globalDefinitions == 0 || baseHeight == xHeight else {
                throw fail("OT1 cedilla ooalign with nonzero globaldefs is unsupported", at: point)
            }
            guard baseHeight == xHeight || state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false else {
                throw fail("OT1 cedilla ooalign with a nonempty everyvbox is unsupported", at: point)
            }
            // Preserve the observable setbox0 assignment in ot1enc.def.
            // The accent branch leaves this base box intact; ooalign consumes
            // it with unhbox. Execute the ordinary assignment so grouping and
            // globaldefs use the same path as a source-level setbox.
            emit(.leaveVerticalMode(point))
            try push(symbolList("0", point) + [controlToken("hbox")] + braceKeyArgument(argument))
            try executeNestedBoxAssignment(controlToken("setbox"))
            guard let box = state.boxes[0] else {
                throw fail("Missing OT1 cedilla base box", at: point)
            }
            if box.height != xHeight { takeBox(0) }
        }
        if stockComposites && mark == 24 && base == 103 {
            guard state.tokenLists[Self.everyVBoxRegister]?.isEmpty != false else {
                throw fail("OT1 cedilla on g with a nonempty everyvbox is unsupported", at: point)
            }
            try checkGlobalDefinitionsSupport(for: "fontsize")
            let parameters = try currentMathFontParameters()
            let layout = MathLayout(baseSize: state.dimensions["fontsize", default: 655360],
                                    metrics: try Self.fixedFontMetrics.get(), parameters: parameters)
            let smallSize = layout.requestedSize(.scriptscript)
            if state.font.face.hasDeclaredSize {
                let family = try textField("family")
                let encoding = try textField("encoding")
                let descriptor = try [encoding, family, textField("series"), textField("shape")].joined(separator: "/")
                let physical = try latinPhysicalFont(descriptor, at: smallSize)
                accent.raisedComma = try .init(face: declaredTextFace(physical.name, family: family, encoding: encoding), size: physical.sizeSP)
            } else {
                accent.raisedComma = .init(face: state.font.face, size: StockTextFace.canonicalSize(smallSize))
            }
        }
        try writeOT1(accent, at: point)
    }

    func writeOT1(_ accent: OT1TextAccent, at point: SourcePoint) throws {
        guard !state.font.isNull else { throw fail("OT1 accent or symbol selection from nullfont is unsupported", at: point) }
        guard !preamble || !measuredGroups.isEmpty || storesBoxWrites else { throw fail("Text before begin of document") }
        try prepareOutput(bytes: accent.baseText.utf8.count + accent.combining.utf8.count, at: point)
        emit(.ot1Text(accent, point))
    }

    /// These compact constructions already consumed their argument. Replaying
    /// everypar before that argument would change TeX's input order, while
    /// emitting a glyph directly would silently omit the paragraph hook.
    /// Existing horizontal paragraphs and restricted boxes need no new hook.
    func checkAccentParagraphHook(at point: SourcePoint) throws {
        guard hookRegistry.startsParagraph || state.tokenLists[12]?.isEmpty == false,
              document || !verticalBoxLevels.isEmpty,
              !inMathMode, !inRestrictedHorizontalBox else { return }
        try advanceLayoutProbe()
        guard pageProbe?.currentSpaceFactor != nil else {
            let hook = hookRegistry.startsParagraph ? "an active para/begin hook" : "a nonempty everypar"
            throw fail("Starting a paragraph with this accent and \(hook) is unsupported; start the paragraph explicitly first", at: point)
        }
    }
}


extension EngineJob {
    /// LaTeX text commands suppress a correction when the argument starts or
    /// ends with \nocorr. The closing check uses the surrounding font shape.
    func enterInlineTextFont() throws {
        // The public command eventually passes the unexpanded contents
        // to LaTeX's non-long text command. Expansions can still end a line
        // or the paragraph once the body starts executing.
        let face = try argument(), body = try argument(allowParagraph: false)
        // The declared-font macros capture the left action before
        // selecting the face and schedule the right one after the group.
        // A custom action may contribute material even for \kern0pt
        // or a lone \nocorr. Let the original argument scanner decide.
        if try body.contains(where: { $0.symbol.name == "nocorr" }) ||
           !hasKernelMeaning(controlToken("maybe@ic"), named: "maybe@ic") {
            var tokens = [controlToken("hmode@bgroup"), controlToken("text@command")]
            tokens.append(contentsOf: braceKeyArgument(body))
            tokens.append(contentsOf: face)
            tokens.append(controlToken("check@icl"))
            tokens.append(contentsOf: body)
            tokens.append(controlToken("check@icr"))
            tokens.append(controlToken("egroup"))
            try push(tokens)
            return
        }
        let check = controlToken("baren@maybeitalic")
        let needsCheck = !body.isEmpty && !(body.count == 1 && body[0].symbol.category == 10)
        var tokens = [controlToken("leavevmode"), controlToken("begingroup")]
        tokens.append(contentsOf: face)
        if needsCheck { tokens.append(check) }
        tokens.append(contentsOf: body)
        tokens.append(controlToken("endgroup"))
        if needsCheck { tokens.append(check) }
        try push(tokens)
    }

    func maybeInsertItalicCorrection(at point: SourcePoint) throws {
        // The trailing check runs after the group has restored the
        // surrounding font. A local \let\maybe@ic\relax, an empty macro,
        // or a new global definition in the body must retain its meaning.
        let helper = controlToken("maybe@ic")
        guard try hasKernelMeaning(helper, named: "maybe@ic") else {
            try push([helper])
            return
        }
        guard try selectedTextFont().metrics.slantSP <= 0 else { return }
        if let next = try raw() {
            let excluded = try expandList([controlToken("nocorrlist")])
            try push([next])
            if excluded.contains(where: { $0.symbol == next.symbol }) { return }
        }
        emit(.fontCommandItalicCorrection(point))
    }
}
