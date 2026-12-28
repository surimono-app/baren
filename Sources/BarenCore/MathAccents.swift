struct MathAccent {
    let family: Int
    let slot: UInt8
    let combining: String
    private init(_ family: Int, _ slot: UInt8, _ combining: String) {
        self.family = family
        self.slot = slot
        self.combining = combining
    }
    init(code: Int) {
        family = code >> 8 & 15
        slot = UInt8(code & 255)
        combining = Self.named.values.first { $0.family == (code >> 8 & 15) && $0.slot == UInt8(code & 255) }?.combining ?? ""
    }
    func combiningMark(in face: MathFont) -> String {
        guard family == 0, !combining.isEmpty else { return combining }
        // Both a local \textfont0 and an operators declaration can put
        // a T1 face here. Among the named OT1 accents, only the printable
        // circumflex and tilde have the same meaning at those T1 slots.
        if CorkText.usesEncoding(face.name) {
            return slot == 0x5E || slot == 0x7E ? combining : ""
        }
        if slot == 0x5F {
            // OT1 Courier has a dot accent. Computer Modern and Latin
            // Modern typewriters use their literal underscore instead.
            let glyph = StockTextGlyph(slot: slot, text: "_", width: 0)
            if glyph.logicalText(in: face.name) == "_" { return "" }
        }
        return combining
    }

    static let named: [String: Self] = [
        "acute": Self(0, 0x13, "\u{0301}"), "grave": Self(0, 0x12, "\u{0300}"),
        "ddot": Self(0, 0x7F, "\u{0308}"), "tilde": Self(0, 0x7E, "\u{0303}"),
        "bar": Self(0, 0x16, "\u{0304}"), "breve": Self(0, 0x15, "\u{0306}"),
        "check": Self(0, 0x14, "\u{030C}"), "hat": Self(0, 0x5E, "\u{0302}"),
        "vec": Self(1, 0x7E, "\u{20D7}"), "dot": Self(0, 0x5F, "\u{0307}"),
        "mathring": Self(0, 0x17, "\u{030A}"), "widehat": Self(3, 0x62, "\u{0302}"),
        "widetilde": Self(3, 0x65, "\u{0303}")
    ]
}

extension MathLayout {
    func accented(_ accent: MathAccent, nucleus: MathItem, upper: MathItem?, lower: MathItem?,
                  style: MathStyle, cramped: Bool) throws -> MathBox {
        let face = try font(family: accent.family, style: style)
        var base = try box(nucleus, style: style, cramped: true)
        let originalWidth = base.widthSP
        var skew: Int64 = 0
        if nucleus.singleGlyph, let glyph = base.runs.first, let name = glyph.texFont, let slot = glyph.texSlot {
            let skewSlot: UInt8?
            let metrics: TeXFontMetrics?
            if let declared = parameters.declaredSkewSlots[name] {
                skewSlot = declared
                metrics = try MathFont.declaredMetrics(named: name)
            } else {
                skewSlot = name.hasPrefix("cmmi") ? 127 : (name.hasPrefix("cmsy") ? 48 : nil)
                metrics = try MathFont.catalog.get()[name]
            }
            if let skewSlot, let metrics,
               case .kern(let raw)? = metrics.pairAction(after: slot, before: skewSlot) {
                skew = TeXFontMetrics.scaleFixWord(raw, sizeSP: glyph.sizeSP)!
            }
        }
        var slot = accent.slot
        var visited: Set<UInt8> = [slot]
        while case .larger(let next)? = face.metrics.delimiterVariant(of: slot),
              let width = face.metrics.width(of: next, at: face.size), width <= originalWidth {
            guard visited.insert(next).inserted else { throw BarenError("Cycle in TFM math accent list") }
            slot = next
        }
        let mark = try face.glyph(slot, text: "")
        var overlap = min(base.ascentSP, face.metrics.xHeight(at: face.size) ?? 0)
        let semanticRun = base.runs.lastIndex { !$0.text.isEmpty }
        if upper != nil || lower != nil {
            let oldHeight = base.ascentSP
            base = try box(.scripts(nucleus, upper: upper, lower: lower), style: style, cramped: cramped)
            overlap += base.ascentSP - oldHeight
        }
        if let semanticRun { base.runs[semanticRun].text += accent.combiningMark(in: face) }
        var result = MathBox()
        result.place(mark, x: skew + half(originalWidth - mark.widthSP),
                     y: -base.ascentSP + overlap - mark.descentSP)
        result.place(base, x: 0, y: 0)
        result.widthSP = base.widthSP
        result.descentSP = base.descentSP
        return result
    }
}
