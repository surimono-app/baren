struct MathAccent {
    let family: Int
    let slot: UInt8
    let combining: String
    init(_ family: Int, _ slot: UInt8, _ combining: String) {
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

// Keep the document limit separate from unrelated line warnings.
// Count a missing accent at layout, even inside a nested paragraph.
struct MathAccentWarnings: Sendable {
    static let limit = 100
    private(set) var messages: [String] = []

    mutating func append(_ message: String) {
        if messages.count < Self.limit {
            messages.append(message)
        } else if messages.count == Self.limit {
            messages.append("Further missing math accent warnings suppressed")
        }
    }

    mutating func merge(_ nested: Self) {
        for message in nested.messages { append(message) }
    }
}

// Collect diagnostics once the chosen math style and font are known.
// Keep one occurrence beyond the limit to report truncation.
final class MathAccentNotices {
    private var messages: [String] = []

    private(set) var recovered = false

    func record(_ message: String, tracing: Int64) {
        recovered = true
        guard tracing > 0 else { return }
        if messages.count <= MathAccentWarnings.limit { messages.append(message) }
    }

    func append(to warnings: inout MathAccentWarnings, at point: SourcePoint) {
        for message in messages {
            warnings.append(message + " at " + point.file + ":" + String(point.line))
        }
    }
}

extension MathFont {
    // A valid fixed scale distinguishes an absent slot from a failure
    // to scale the metrics to a particular requested size.
    func hasAccent(_ slot: UInt8) -> Bool {
        metrics.width(of: slot, at: 65_536) != nil
    }
}

extension MathLayout {
    // A missing accent over a character leaves that character exposed
    // to Japanese widow handling and to margin protrusion. Only inspect
    // a nucleus that has actually been boxed in this style.
    func recoveredAccentCharacter(_ item: MathItem, style: MathStyle) throws -> MathItem? {
        switch item {
        case .group(let items):
            var current = style
            var changed = false
            var result = items
            for (i, child) in items.enumerated() {
                current = current.after(child)
                if let restored = try recoveredAccentCharacter(child, style: current) {
                    result[i] = restored
                    changed = true
                }
            }
            return changed ? .group(result) : nil
        case .classed(let kind, let body):
            guard let recovered = try recoveredAccentCharacter(body, style: style) else { return nil }
            return .classed(kind, recovered)
        case .operatorNucleus(let body, let placement):
            guard let recovered = try recoveredAccentCharacter(body, style: style) else { return nil }
            return .operatorNucleus(recovered, placement)
        case .accent(let accent, let body):
            guard let face = try characterFont(family: accent.family, style: style, accent: true) else { return nil }
            guard !face.hasAccent(accent.slot) else { return nil }
            return try recoveredAccentCharacter(body, style: style) ?? body
        case .scripts(let base, let upper, let lower):
            let body = try recoveredAccentCharacter(base, style: style)
            let top = try upper.flatMap { try recoveredAccentCharacter($0, style: style.scriptChild) }
            let bottom = try lower.flatMap { try recoveredAccentCharacter($0, style: style.scriptChild) }
            guard body != nil || top != nil || bottom != nil else { return nil }
            return .scripts(body ?? base, upper: top ?? upper, lower: bottom ?? lower)
        default:
            return nil
        }
    }

    func accented(_ accent: MathAccent, nucleus: MathItem, upper: MathItem?, lower: MathItem?,
                  style: MathStyle, cramped: Bool) throws -> MathBox {
        let face = try characterFont(family: accent.family, style: style, accent: true)
        // TeX fetches the accent before boxing the nucleus. A missing
        // character leaves the nucleus and its scripts in the original
        // style.
        guard let face, face.hasAccent(accent.slot) else {
            if let face {
                let message = "Missing math accent in " + face.name + " at slot " + String(accent.slot)
                guard let notices, parameters.tracingLostChars < 3 else { throw BarenError(message) }
                notices.record(message, tracing: parameters.tracingLostChars)
            }
            if upper != nil || lower != nil {
                return try box(.scripts(nucleus, upper: upper, lower: lower), style: style, cramped: cramped)
            }
            return try box(nucleus, style: style, cramped: cramped)
        }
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
        let mark = try face.glyph(slot, text: "", accent: true)
        var overlap = min(base.ascentSP, face.metrics.xHeight(at: face.size) ?? 0)
        let semanticRun = base.runs.lastIndex { !$0.text.isEmpty }
        if upper != nil || lower != nil {
            let oldHeight = base.ascentSP
            base = try box(.scripts(nucleus, upper: upper, lower: lower), style: style, cramped: cramped)
            overlap += base.ascentSP - oldHeight
        }
        if let semanticRun {
            // A variable accent can select a different OT1 face, e.g.
            // the bold math alphabet. The slot still denotes the same mark.
            let combining: String
            if slot == 127, EulerRomanText.names.contains(face.name) {
                combining = ""
            } else if !accent.combining.isEmpty {
                combining = accent.combiningMark(in: face)
            } else if face.usesOT1AccentSlot(accent.slot) || CorkText.usesEncoding(face.name) {
                // A math alphabet can contain the same accents as the
                // operators family. Check the slot in the selected face.
                combining = MathAccent(code: Int(accent.slot)).combiningMark(in: face)
            } else if accent.slot == 0x5E, face.name.hasPrefix("eufm") || face.name.hasPrefix("eufb") {
                // Euler Fraktur has asciicircum here. Other slots such as
                // 0x7F (onealt) must not inherit an OT1 accent meaning.
                combining = "\u{0302}"
            } else {
                combining = ""
            }
            base.runs[semanticRun].text += combining
        }
        var result = MathBox()
        place(mark, in: &result, as: .accent, x: skew + half(originalWidth - mark.widthSP),
              y: -base.ascentSP + overlap - mark.descentSP)
        place(base, in: &result, as: .nucleus, x: 0, y: 0)
        result.widthSP = base.widthSP
        result.descentSP = base.descentSP
        return result
    }
}
