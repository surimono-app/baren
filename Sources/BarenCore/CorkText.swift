// LaTeX-derived T1 declarations retain LPPL-1.3c-or-later; see Notices/LaTeX-command-format.md.
// EC-derived encoding data retains the terms in Resources/EC-Fonts-License.txt.
import BarenParagraph

/// Cork (T1) physical slots, from the EC encoding vector and LaTeX t1enc.def.
/// Input markers are internal only: Page IR and copied text use the logical
/// character below, while widths, ligatures and kerns use the original slot.
enum CorkText {
    static func usesEncoding(_ name: String) -> Bool {
        NewTXFonts.t1.contains(name) || ECTextFonts.names.contains(name) ||
            PSNFSSTimesFace(rawValue: name)?.isT1 == true ||
            PSNFSSPalatinoFace(rawValue: name) != nil || PSNFSSCourierFace(rawValue: name)?.isT1 == true ||
            PSNFSSHelveticaFace(rawValue: name)?.isT1 == true
    }

    static func missingVirtualGlyph(_ slot: UInt8, in name: String) -> String? {
        VirtualFont(name: name)?.missingGlyph(slot)
    }

    /// The bound PSNFSS virtual font. Its name selects at most one face.
    enum VirtualFont {
        case times(PSNFSSTimesFace), palatino(PSNFSSPalatinoFace)
        case courier(PSNFSSCourierFace), helvetica(PSNFSSHelveticaFace)

        init?(name: String) {
            if let face = PSNFSSTimesFace(rawValue: name) { self = .times(face) }
            else if let face = PSNFSSPalatinoFace(rawValue: name) { self = .palatino(face) }
            else if let face = PSNFSSCourierFace(rawValue: name) { self = .courier(face) }
            else if let face = PSNFSSHelveticaFace(rawValue: name) { self = .helvetica(face) }
            else { return nil }
        }

        func missingGlyph(_ slot: UInt8) -> String? {
            switch self {
            case .times(let face): return face.missingGlyph(slot)
            case .palatino(let face): return face.missingGlyph(slot)
            case .courier(let face): return face.missingGlyph(slot)
            case .helvetica(let face): return face.missingGlyph(slot)
            }
        }
    }

    static let markerBase: UInt32 = 0xF0000
    static func slot(for scalar: Unicode.Scalar) -> UInt8? {
        guard (markerBase..<(markerBase + 256)).contains(scalar.value) else { return nil }
        return UInt8(scalar.value - markerBase)
    }
    static func marker(for slot: UInt8) -> Unicode.Scalar {
        Unicode.Scalar(markerBase + UInt32(slot))!
    }
    static let characters: [UInt8: String] = [
        0: "`",
        1: "´",
        2: "ˆ",
        3: "˜",
        4: "¨",
        5: "˝",
        6: "˚",
        7: "ˇ",
        8: "˘",
        9: "¯",
        10: "˙",
        11: "¸",
        12: "˛",
        13: "‚",
        14: "‹",
        15: "›",
        16: "“",
        17: "”",
        18: "„",
        19: "«",
        20: "»",
        21: "–",
        22: "—",
        23: "\u{200B}",
        24: "₀",
        25: "ı",
        26: "ȷ",
        27: "ﬀ",
        28: "ﬁ",
        29: "ﬂ",
        30: "ﬃ",
        31: "ﬄ",
        32: "␣",
        33: "!",
        34: "\"",
        35: "#",
        36: "$",
        37: "%",
        38: "&",
        39: "’",
        40: "(",
        41: ")",
        42: "*",
        43: "+",
        44: ",",
        45: "-",
        46: ".",
        47: "/",
        48: "0",
        49: "1",
        50: "2",
        51: "3",
        52: "4",
        53: "5",
        54: "6",
        55: "7",
        56: "8",
        57: "9",
        58: ":",
        59: ";",
        60: "<",
        61: "=",
        62: ">",
        63: "?",
        64: "@",
        65: "A",
        66: "B",
        67: "C",
        68: "D",
        69: "E",
        70: "F",
        71: "G",
        72: "H",
        73: "I",
        74: "J",
        75: "K",
        76: "L",
        77: "M",
        78: "N",
        79: "O",
        80: "P",
        81: "Q",
        82: "R",
        83: "S",
        84: "T",
        85: "U",
        86: "V",
        87: "W",
        88: "X",
        89: "Y",
        90: "Z",
        91: "[",
        92: "\\",
        93: "]",
        94: "^",
        95: "_",
        96: "‘",
        97: "a",
        98: "b",
        99: "c",
        100: "d",
        101: "e",
        102: "f",
        103: "g",
        104: "h",
        105: "i",
        106: "j",
        107: "k",
        108: "l",
        109: "m",
        110: "n",
        111: "o",
        112: "p",
        113: "q",
        114: "r",
        115: "s",
        116: "t",
        117: "u",
        118: "v",
        119: "w",
        120: "x",
        121: "y",
        122: "z",
        123: "{",
        124: "|",
        125: "}",
        126: "~",
        127: "-",
        128: "Ă",
        129: "Ą",
        130: "Ć",
        131: "Č",
        132: "Ď",
        133: "Ě",
        134: "Ę",
        135: "Ğ",
        136: "Ĺ",
        137: "Ľ",
        138: "Ł",
        139: "Ń",
        140: "Ň",
        141: "Ŋ",
        142: "Ő",
        143: "Ŕ",
        144: "Ř",
        145: "Ś",
        146: "Š",
        147: "Ş",
        148: "Ť",
        149: "Ţ",
        150: "Ű",
        151: "Ů",
        152: "Ÿ",
        153: "Ź",
        154: "Ž",
        155: "Ż",
        156: "Ĳ",
        157: "İ",
        158: "đ",
        159: "§",
        160: "ă",
        161: "ą",
        162: "ć",
        163: "č",
        164: "ď",
        165: "ě",
        166: "ę",
        167: "ğ",
        168: "ĺ",
        169: "ľ",
        170: "ł",
        171: "ń",
        172: "ň",
        173: "ŋ",
        174: "ő",
        175: "ŕ",
        176: "ř",
        177: "ś",
        178: "š",
        179: "ş",
        180: "ť",
        181: "ţ",
        182: "ű",
        183: "ů",
        184: "ÿ",
        185: "ź",
        186: "ž",
        187: "ż",
        188: "ĳ",
        189: "¡",
        190: "¿",
        191: "£",
        192: "À",
        193: "Á",
        194: "Â",
        195: "Ã",
        196: "Ä",
        197: "Å",
        198: "Æ",
        199: "Ç",
        200: "È",
        201: "É",
        202: "Ê",
        203: "Ë",
        204: "Ì",
        205: "Í",
        206: "Î",
        207: "Ï",
        208: "Ð",
        209: "Ñ",
        210: "Ò",
        211: "Ó",
        212: "Ô",
        213: "Õ",
        214: "Ö",
        215: "Œ",
        216: "Ø",
        217: "Ù",
        218: "Ú",
        219: "Û",
        220: "Ü",
        221: "Ý",
        222: "Þ",
        223: "ẞ",
        224: "à",
        225: "á",
        226: "â",
        227: "ã",
        228: "ä",
        229: "å",
        230: "æ",
        231: "ç",
        232: "è",
        233: "é",
        234: "ê",
        235: "ë",
        236: "ì",
        237: "í",
        238: "î",
        239: "ï",
        240: "ð",
        241: "ñ",
        242: "ò",
        243: "ó",
        244: "ô",
        245: "õ",
        246: "ö",
        247: "œ",
        248: "ø",
        249: "ù",
        250: "ú",
        251: "û",
        252: "ü",
        253: "ý",
        254: "þ",
        255: "ß",
    ]
    static let accents: [String: (slot: UInt8, combining: String)] = [
        "`": (0, "\u{0300}"),
        "'": (1, "\u{0301}"),
        "^": (2, "\u{0302}"),
        "~": (3, "\u{0303}"),
        "\"": (4, "\u{0308}"),
        "H": (5, "\u{030B}"),
        "r": (6, "\u{030A}"),
        "v": (7, "\u{030C}"),
        "u": (8, "\u{0306}"),
        "=": (9, "\u{0304}"),
        ".": (10, "\u{0307}"),
    ]
    static let symbols: [(String, UInt8)] = [
        ("AE", 198),
        ("DH", 208),
        ("DJ", 208),
        ("L", 138),
        ("NG", 141),
        ("OE", 215),
        ("O", 216),
        ("SS", 223),
        ("TH", 222),
        ("ae", 230),
        ("dh", 240),
        ("dj", 158),
        ("guillemetleft", 19),
        ("guillemetright", 20),
        ("guillemotleft", 19),
        ("guillemotright", 20),
        ("guilsinglleft", 14),
        ("guilsinglright", 15),
        ("i", 25),
        ("j", 26),
        ("ij", 188),
        ("IJ", 156),
        ("l", 170),
        ("ng", 173),
        ("oe", 247),
        ("o", 248),
        ("quotedblbase", 18),
        ("quotesinglbase", 13),
        ("ss", 255),
        ("textasciicircum", 94),
        ("textasciitilde", 126),
        ("textbackslash", 92),
        ("textbar", 124),
        ("textbraceleft", 123),
        ("textbraceright", 125),
        ("textcompwordmark", 23),
        ("textdollar", 36),
        ("textemdash", 22),
        ("textendash", 21),
        ("textexclamdown", 189),
        ("textgreater", 62),
        ("textless", 60),
        ("textquestiondown", 190),
        ("textquotedblleft", 16),
        ("textquotedblright", 17),
        ("textquotedbl", 34),
        ("textquoteleft", 96),
        ("textquoteright", 39),
        ("textsection", 159),
        ("textsterling", 191),
        ("textunderscore", 95),
        ("textvisiblespace", 32),
        ("th", 254),
    ]
    static let composites: [(String, String, UInt8)] = [
        (".", "i", 105),
        (".", "\\i", 105),
        ("u", "A", 128),
        ("k", "A", 129),
        ("'", "C", 130),
        ("v", "C", 131),
        ("v", "D", 132),
        ("v", "E", 133),
        ("k", "E", 134),
        ("u", "G", 135),
        ("'", "L", 136),
        ("v", "L", 137),
        ("'", "N", 139),
        ("v", "N", 140),
        ("H", "O", 142),
        ("'", "R", 143),
        ("v", "R", 144),
        ("'", "S", 145),
        ("v", "S", 146),
        ("c", "S", 147),
        ("v", "T", 148),
        ("c", "T", 149),
        ("H", "U", 150),
        ("r", "U", 151),
        ("\"", "Y", 152),
        ("'", "Z", 153),
        ("v", "Z", 154),
        (".", "Z", 155),
        (".", "I", 157),
        ("u", "a", 160),
        ("k", "a", 161),
        ("'", "c", 162),
        ("v", "c", 163),
        ("v", "d", 164),
        ("v", "e", 165),
        ("k", "e", 166),
        ("u", "g", 167),
        ("'", "l", 168),
        ("v", "l", 169),
        ("'", "n", 171),
        ("v", "n", 172),
        ("H", "o", 174),
        ("'", "r", 175),
        ("v", "r", 176),
        ("'", "s", 177),
        ("v", "s", 178),
        ("c", "s", 179),
        ("v", "t", 180),
        ("c", "t", 181),
        ("H", "u", 182),
        ("r", "u", 183),
        ("\"", "y", 184),
        ("'", "z", 185),
        ("v", "z", 186),
        (".", "z", 187),
        ("`", "A", 192),
        ("'", "A", 193),
        ("^", "A", 194),
        ("~", "A", 195),
        ("\"", "A", 196),
        ("r", "A", 197),
        ("c", "C", 199),
        ("`", "E", 200),
        ("'", "E", 201),
        ("^", "E", 202),
        ("\"", "E", 203),
        ("`", "I", 204),
        ("'", "I", 205),
        ("^", "I", 206),
        ("\"", "I", 207),
        ("~", "N", 209),
        ("`", "O", 210),
        ("'", "O", 211),
        ("^", "O", 212),
        ("~", "O", 213),
        ("\"", "O", 214),
        ("`", "U", 217),
        ("'", "U", 218),
        ("^", "U", 219),
        ("\"", "U", 220),
        ("'", "Y", 221),
        ("`", "a", 224),
        ("'", "a", 225),
        ("^", "a", 226),
        ("~", "a", 227),
        ("\"", "a", 228),
        ("r", "a", 229),
        ("c", "c", 231),
        ("`", "e", 232),
        ("'", "e", 233),
        ("^", "e", 234),
        ("\"", "e", 235),
        ("`", "i", 236),
        ("`", "\\i", 236),
        ("'", "i", 237),
        ("'", "\\i", 237),
        ("^", "i", 238),
        ("^", "\\i", 238),
        ("\"", "i", 239),
        ("\"", "\\i", 239),
        ("~", "n", 241),
        ("`", "o", 242),
        ("'", "o", 243),
        ("^", "o", 244),
        ("~", "o", 245),
        ("\"", "o", 246),
        ("`", "u", 249),
        ("'", "u", 250),
        ("^", "u", 251),
        ("\"", "u", 252),
        ("'", "y", 253),
    ]

    // These are normal format macros so a package may save, replace or inspect
    // a declaration. An undeclared below-base construction is diagnosed;
    // precomposed cedilla/ogonek characters still use the original T1 slot.
    static let definitions: String = {
        // These plain-format macros call the current ring accent. Keeping
        // them as macros also preserves saved aliases and local replacement.
        var lines: [String] = [#"\def\aa{\r a}\def\AA{\r A}"#]
        for (name, value) in accents.sorted(by: { $0.key < $1.key }) {
            lines.append("\\DeclareTextAccent{\\" + name + "}{T1}{" + String(value.slot) + "}")
        }
        for name in ["b", "c", "d", "k"] {
            lines.append("\\DeclareTextCommand{\\" + name + "}{T1}[1]{\\errmessage{Unsupported T1 non-composite below-base accent}}")
        }
        for (name, slot) in symbols {
            lines.append("\\DeclareTextSymbol{\\" + name + "}{T1}{" + String(slot) + "}")
        }
        for (name, base, slot) in composites {
            lines.append("\\DeclareTextComposite{\\" + name + "}{T1}{" + base + "}{" + String(slot) + "}")
        }
        return lines.joined(separator: "\n")
    }()
}

extension EngineJob {
    func writeCorkSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, state.font.face.isCork else { return false }
        guard let slot = UInt8(exactly: code), CorkText.characters[slot] != nil else {
            throw fail("Rendering this T1 font slot is unavailable: " + String(code), at: point)
        }
        if code == 32 { try writeLiteralSpace(at: point) }
        else if (33...126).contains(code) { try writeScalar(Unicode.Scalar(code)!, at: point) }
        else { try writeScalar(CorkText.marker(for: slot), at: point) }
        return true
    }

    func writeCorkAccent(mark: UInt8, at point: SourcePoint) throws {
        guard state.font.face.isCork,
              let (_, accent) = CorkText.accents.first(where: { $0.value.slot == mark }) else {
            throw fail("Unsupported declared T1 accent in the selected physical encoding", at: point)
        }
        try checkAccentParagraphHook(at: point)
        guard state.tokenLists[Self.everyHBoxRegister]?.isEmpty != false else {
            throw fail("T1 non-composite accent with a nonempty everyhbox is unsupported", at: point)
        }
        guard state.globalDefinitions == 0 else {
            throw fail("T1 non-composite accent with nonzero globaldefs is unsupported", at: point)
        }
        guard afterAssignmentToken == nil else {
            throw fail("T1 non-composite accent with a pending afterassignment is unsupported", at: point)
        }
        let tokens = try expandList(argument())
        if tokens.isEmpty {
            try writeOT1(.init(mark: mark, base: nil, combining: "", baseText: CorkText.characters[mark]!,
                              stockComposites: false, cork: true), at: point)
            return
        }
        guard tokens.count == 1 else { throw fail("T1 accent requires one base character", at: point) }
        let token = tokens[0]
        let base: UInt8
        if case .characterConstant(let code)? = getMeaning(token), let code = UInt8(exactly: code) { base = code }
        else if case .character(let scalar, let category) = token.symbol, [11,12].contains(category),
                let code = UInt8(exactly: scalar.value) { base = code }
        else { throw fail("T1 accent requires one base character", at: point) }
        guard let logical = CorkText.characters[base] else { throw fail("Unknown T1 accent base", at: point) }
        let text = base == 25 ? "i" : (base == 26 ? "j" : logical)
        try writeOT1(.init(mark: mark, base: base, combining: accent.combining,
                          baseText: text, stockComposites: false, cork: true), at: point)
    }
}
