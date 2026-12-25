import BarenParagraph

extension BarenPage {
    /// The caller has already applied the baseline shift. Keep math, marks,
    /// and migrating material on their own layout paths.
    mutating func appendText(_ fragment: Fragment, at x: Int64, baseline: Int64,
                             role: String, textFaces: LayoutTextMetrics) throws {
        guard fragment.formula == nil, fragment.mark == nil, fragment.verticalAdjustment == nil,
              fragment.leader == nil, fragment.verticalRule == nil else {
            throw EngineDiagnostic(point: fragment.source, reason: "Unexpected non-text material in page text")
        }
        let effectiveRole = role == "body" ? fragment.role : role
        if let glyph = fragment.japanese {
            guard let scalar = Unicode.Scalar(glyph.code), let offset = glyph.font.inkOffset(for: glyph.code) else {
                throw EngineDiagnostic(point: fragment.source, reason: "No verified Japanese VF packet and outline for U+" + String(glyph.code, radix: 16, uppercase: true))
            }
            appendRun(GlyphRun(text: String(scalar), xSP: x, ySP: baseline,
                sizeSP: glyph.font.sizeSP, advanceSP: fragment.width, role: effectiveRole, link: fragment.link,
                source: fragment.source, japaneseFont: glyph.font.name, inkOffsetSP: offset,
                japaneseDVICharacter: glyph.font.usesJIS ? glyph.font.metricCode(glyph.code) : nil,
                outlineSizeSP: glyph.font.outlineSizeSP))
            return
        }
        if let glyph = fragment.encodedGlyph {
            let overprintRun = glyph.overprint.map { mark in
                GlyphRun(text: "", xSP: x + mark.x, ySP: baseline + mark.y,
                    sizeSP: mark.size ?? fragment.size, advanceSP: mark.width, role: effectiveRole,
                    link: fragment.link, source: fragment.source, textFace: fragment.font == .regular ? nil : fragment.font,
                    texFont: mark.font ?? glyph.font, texSlot: mark.slot)
            }
            if let overprintRun, glyph.overprint?.afterBase != true { appendRun(overprintRun) }
            appendRun(GlyphRun(text: glyph.text, xSP: x + glyph.originX, ySP: baseline, sizeSP: fragment.size,
                advanceSP: glyph.paintWidth ?? glyph.width, role: effectiveRole, link: fragment.link,
                source: fragment.source, textFace: fragment.font == .regular ? nil : fragment.font,
                texFont: glyph.font, texSlot: glyph.slot))
            if let overprintRun, glyph.overprint?.afterBase == true { appendRun(overprintRun) }
            return
        }
        guard !fragment.text.isEmpty else { return }
        if textFaces.profile == .computerModern && (!fragment.origins.isEmpty || fragment.expandedGlyphs != nil) {
            let stock = try StockTextFace.select(fragment.font, at: fragment.size)
            var position = x, offset = 0, span = 0, origin = fragment.source
            func place(_ glyph: StockTextGlyph, advance: Int64, rate: Int64) {
                while span < fragment.origins.count, fragment.origins[span].offset <= offset {
                    origin = fragment.origins[span].point
                    span += 1
                }
                appendRun(GlyphRun(text: glyph.logicalText(in: stock.name), xSP: position, ySP: baseline,
                    sizeSP: fragment.size, advanceSP: advance, role: effectiveRole,
                    link: fragment.link, source: origin, textFace: fragment.font == .regular ? nil : fragment.font,
                    texFont: stock.name, texSlot: glyph.slot, horizontalPermille: rate == 0 ? nil : 1000 + rate))
                position += advance + glyph.kernAfter
                offset += glyph.text.utf8.count
            }
            if let placements = fragment.expandedGlyphs {
                for item in placements { place(item.glyph, advance: item.advanceSP, rate: item.rate) }
            } else {
                for glyph in try stock.shape(fragment.text, at: fragment.size).glyphs {
                    place(glyph, advance: glyph.width, rate: 0)
                }
            }
            return
        }
        let run = GlyphRun(text: fragment.text, xSP: x, ySP: baseline, sizeSP: fragment.size,
                           advanceSP: fragment.width, role: effectiveRole, link: fragment.link,
                           source: fragment.source, textFace: fragment.font == .regular ? nil : fragment.font,
                           glyphOffsetsSP: try textFaces.glyphOffsets(fragment.text, at: fragment.size, font: fragment.font))
        appendRun(run)
    }
}
