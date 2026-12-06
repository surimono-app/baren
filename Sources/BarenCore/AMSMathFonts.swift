// Glyph names in the AMS symbol fonts do not always have an Adobe Glyph
// List Unicode value. PDF selection uses this logical character alongside
// the original eight-bit slot used for all positioning and drawing.
enum AMSMathFonts {
    static let symbols: [(String, UInt8, String)] = [
        ("msam", 0x03, "□"), ("msam", 0x06, "◊"), ("msam", 0x0A, "⇌"),
        ("msam", 0x20, "⇝"), ("msam", 0x40, "⊏"), ("msam", 0x41, "⊐"),
        ("msam", 0x42, "▷"), ("msam", 0x43, "◁"), ("msam", 0x44, "⊵"), ("msam", 0x45, "⊴"),
        ("msam", 0x5C, "∠"), ("msam", 0x70, "⌜"), ("msam", 0x71, "⌝"),
        ("msam", 0x78, "⌞"), ("msam", 0x79, "⌟"), ("msbm", 0x66, "℧"), ("msbm", 0x7E, "ℏ")
    ]
    static let mapping: [String: [UInt8: String]] = {
        var result: [String: [UInt8: String]] = [:]
        for (font, slot, text) in symbols { result[font, default: [:]][slot] = text }
        return result
    }()

    static func text(for font: String, slot: UInt8) -> String? {
        if (font.hasPrefix("euf") || font.hasPrefix("msbm")) &&
            ((65...90).contains(slot) || (font.hasPrefix("euf") && (97...122).contains(slot))) {
            return String(decoding: [slot], as: UTF8.self)
        }
        return mapping[String(font.prefix(4))]?[slot]
    }
}
