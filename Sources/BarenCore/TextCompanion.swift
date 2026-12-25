import BarenParagraph
#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Single-slot LaTeX text commands for the Computer Modern TS1 encoding.
/// The control sequence chooses the encoding. A numeric OT1 character with
/// the same slot number still belongs to the current OT1 font.
enum TextCompanion {
    // Names sharing a slot have the same visual and logical character.
    static let named: [String: EncodedTextSymbol] = {
        let entries: [(String, UInt8, String)] = [
            ("textleftarrow", 24, "←"), ("textrightarrow", 25, "→"),
            ("textdollar", 36, "$"), ("textquotesingle", 39, "'"),
            ("textasteriskcentered", 42, "⁎"), ("textfractionsolidus", 47, "⁄"), ("textminus", 61, "−"),
            ("textmho", 77, "℧"), ("textohm", 87, "Ω"),
            ("textlbrackdbl", 91, "⟦"), ("textrbrackdbl", 93, "⟧"),
            ("textuparrow", 94, "↑"), ("textdownarrow", 95, "↓"),
            ("textasciigrave", 96, "`"), ("textmusicalnote", 110, "♪"),
            ("textasciibreve", 128, "˘"), ("textasciicaron", 129, "ˇ"),
            ("textacutedbl", 130, "˝"), ("textgravedbl", 131, "˵"),
            ("textdagger", 132, "†"), ("textdaggerdbl", 133, "‡"),
            ("textbardbl", 134, "‖"), ("textperthousand", 135, "‰"),
            ("textbullet", 136, "•"), ("textcelsius", 137, "℃"),
            ("textflorin", 140, "ƒ"), ("textcolonmonetary", 141, "₡"),
            ("textwon", 142, "₩"), ("textnaira", 143, "₦"),
            ("textguarani", 144, "₲"), ("textpeso", 145, "₱"),
            ("textlira", 146, "₤"), ("textrecipe", 147, "℞"),
            ("textinterrobang", 148, "‽"), ("textinterrobangdown", 149, "⸘"),
            ("textdong", 150, "₫"), ("texttrademark", 151, "™"),
            ("textpertenthousand", 152, "‱"), ("textbaht", 154, "฿"),
            ("textnumero", 155, "№"), ("textestimated", 157, "℮"),
            ("textopenbullet", 158, "◦"), ("textservicemark", 159, "℠"),
            ("textlquill", 160, "⁅"), ("textrquill", 161, "⁆"),
            ("textcent", 162, "¢"), ("textsterling", 163, "£"),
            ("textcurrency", 164, "¤"), ("textyen", 165, "¥"),
            ("textbrokenbar", 166, "¦"), ("textsection", 167, "§"),
            ("textasciidieresis", 168, "¨"), ("textcopyright", 169, "©"),
            ("textordfeminine", 170, "ª"), ("textcopyleft", 171, "🄯"),
            ("textlnot", 172, "¬"), ("textcircledP", 173, "℗"),
            ("textregistered", 174, "®"), ("textasciimacron", 175, "¯"),
            ("textdegree", 176, "°"), ("textpm", 177, "±"),
            ("texttwosuperior", 178, "²"), ("textthreesuperior", 179, "³"),
            ("textasciiacute", 180, "´"), ("textmu", 181, "µ"),
            ("textparagraph", 182, "¶"), ("textperiodcentered", 183, "·"),
            ("textreferencemark", 184, "※"), ("textonesuperior", 185, "¹"),
            ("textordmasculine", 186, "º"), ("textsurd", 187, "√"),
            ("textonequarter", 188, "¼"), ("textonehalf", 189, "½"),
            ("textthreequarters", 190, "¾"), ("texteuro", 191, "€"),
            ("texttimes", 214, "×"), ("textdiv", 246, "÷")
        ]
        var result: [String: EncodedTextSymbol] = [:]
        for (commands, slot, text) in entries {
            for name in commands.split(separator: " ") {
                result[String(name)] = EncodedTextSymbol(slot: slot, text: text)
            }
        }
        return result
    }()

    // Unicode input follows the corresponding LaTeX text control sequence.
    // Keeping its name allows a document's own redefinition to intervene.
    static let unicodeCommands: [UInt32: String] = [
        0x00A2: "textcent", 0x00A3: "textsterling", 0x00A4: "textcurrency",
        0x00A5: "textyen", 0x00A6: "textbrokenbar", 0x00A7: "textsection",
        0x00A8: "textasciidieresis", 0x00A9: "textcopyright", 0x00AA: "textordfeminine",
        0x00AC: "textlnot", 0x00AE: "textregistered", 0x00AF: "textasciimacron",
        0x00B0: "textdegree", 0x00B1: "textpm", 0x00B2: "texttwosuperior",
        0x00B3: "textthreesuperior", 0x00B4: "textasciiacute", 0x00B5: "textmu",
        0x204E: "textasteriskcentered", 0x00B6: "textparagraph", 0x00B7: "textperiodcentered", 0x00B9: "textonesuperior",
        0x00BA: "textordmasculine", 0x00BC: "textonequarter", 0x00BD: "textonehalf",
        0x00BE: "textthreequarters", 0x00D7: "texttimes", 0x00F7: "textdiv",
        0x0192: "textflorin", 0x02C7: "textasciicaron", 0x02D8: "textasciibreve",
        0x02DD: "textacutedbl", 0x0E3F: "textbaht", 0x2016: "textbardbl",
        0x2020: "textdagger", 0x2021: "textdaggerdbl", 0x2022: "textbullet",
        0x2030: "textperthousand", 0x2031: "textpertenthousand", 0x203B: "textreferencemark",
        0x203D: "textinterrobang", 0x2044: "textfractionsolidus", 0x20A1: "textcolonmonetary",
        0x20A4: "textlira", 0x20A6: "textnaira", 0x20A9: "textwon",
        0x20AB: "textdong", 0x20AC: "texteuro", 0x20B1: "textpeso",
        0x2103: "textcelsius", 0x2116: "textnumero", 0x2117: "textcircledP",
        0x211E: "textrecipe", 0x2120: "textservicemark", 0x2122: "texttrademark",
        0x2126: "textohm", 0x2127: "textmho", 0x212E: "textestimated",
        0x2190: "textleftarrow", 0x2191: "textuparrow", 0x2192: "textrightarrow",
        0x2193: "textdownarrow", 0x25E6: "textopenbullet", 0x266A: "textmusicalnote",
    ]

    // Each design size has its own TC metrics, including the noninteger NFSS sizes.
    static let sizes: [Int64] = [327680, 393216, 458752, 524288, 589824, 655360,
                                 717619, 786432, 943718, 1132462, 1359217, 1630536]
    static let designs = ["0500", "0600", "0700", "0800", "0900", "1000",
                          "1095", "1200", "1440", "1728", "2074", "2488"]

    // The DVI driver advances a set_char by the physical TFM width, even
    // when the page record has a separate positioning or overprint advance.
    static func physicalWidth(of slot: UInt8, in name: String, at size: Int64) throws -> Int64? {
        try physicalDimensions(of: slot, in: name, at: size)?.0
    }

    static func physicalDimensions(of slot: UInt8, in name: String, at size: Int64) throws -> (Int64, Int64, Int64)? {
        guard dviHeaders[name] != nil,
              let family = ["tcrm", "tcti", "tcsl", "tcbx"].firstIndex(of: String(name.prefix(4))),
              let design = designs.firstIndex(of: String(name.dropFirst(4))) else { return nil }
        let bytes = PackageResources.BarenCompanionMetrics_bin
        let offset = ((family * designs.count + design) * 256 + Int(slot)) * 12
        guard offset + 11 < bytes.count else { throw BarenError("Truncated TS1 metrics") }
        func scaled(_ index: Int) -> Int64? {
            let raw = UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16
                | UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
            guard raw != 0x80000000 else { return nil }
            return TeXFontMetrics.scaleFixWord(raw, sizeSP: size)
        }
        guard let width = scaled(offset), let height = scaled(offset + 4), let depth = scaled(offset + 8) else { return nil }
        return (width, height, depth)
    }

    static func glyph(_ symbol: EncodedTextSymbol, face: TextFace, at size: Int64) throws -> EncodedTextGlyph {
        guard let design = sizes.firstIndex(of: size) else {
            throw BarenError("Unsupported stock TS1 size: " + String(size) + " sp")
        }
        let family: (index: Int, prefix: String)
        switch face {
        case .sans, .computerModern, .latinModern, .psnfss, .psnfssPalatino, .psnfssCourier, .psnfssHelvetica, .dvips, .unknown: throw BarenError("TS1 symbols in this font family require an unavailable font")
        case .regular, .smallCaps: family = (0, "tcrm")
        case .italic: family = (1, "tcti")
        case .slanted: family = (2, "tcsl")
        case .bold: family = (3, "tcbx")
        }
        let name = family.prefix + designs[design]
        // The generated table keeps the original signed 12.20 fix_words for
        // width, height and depth. Scaling and rounding use TeX's TFM routine.
        let bytes = PackageResources.BarenCompanionMetrics_bin
        let start = ((family.index * designs.count + design) * 256 + Int(symbol.slot)) * 12
        func scaled(_ offset: Int) throws -> Int64 {
            let i = start + offset
            guard i + 3 < bytes.count else { throw BarenError("Truncated TS1 metrics") }
            let raw = UInt32(bytes[i]) << 24 | UInt32(bytes[i+1]) << 16 | UInt32(bytes[i+2]) << 8 | UInt32(bytes[i+3])
            guard raw != 0x80000000, let dimension = TeXFontMetrics.scaleFixWord(raw, sizeSP: size) else {
                throw BarenError("Missing TS1 metrics for " + name + " slot " + String(symbol.slot))
            }
            return dimension
        }
        return try EncodedTextGlyph(font: name, slot: symbol.slot, text: symbol.text,
                         width: scaled(0), height: scaled(4), depth: scaled(8))
    }
}
