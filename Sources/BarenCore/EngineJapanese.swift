/// Selects the lexical rules of a job independently from its Latin text fonts.
/// The upTeX profile implements the tested character primitives of e-upTeX u1.30.
#if hasAttribute(nonexhaustive)
@nonexhaustive
#endif
public enum BarenEngineProfile: String, Codable, Sendable {
    case standard
    /// Opt in to the direct pdfTeX macro driver. The historical standard
    /// profile keeps its DVI-mode package selection for existing projects.
    case pdfTeX = "pdftex"
    case dvi
    case upTeX = "uptex"
    case pTeX = "ptex"

    var usesPDFTeXFormat: Bool { self == .standard || self == .pdfTeX }
    var usesPDFTeXPrimitives: Bool { usesPDFTeXFormat || self == .dvi }
    var isJapanese: Bool { self == .pTeX || self == .upTeX }
    var yokoEncoding: String { self == .pTeX ? "JY1" : "JY2" }
    var tateEncoding: String { self == .pTeX ? "JT1" : "JT2" }
    func hasJapanesePrimitive(_ name: String) -> Bool {
        isJapanese && (UpTeXCharacters.primitives.contains(name) || (self == .pTeX && PTeXCharacters.primitives.contains(name)))
    }
    func isKanjiEncoding(_ name: String) -> Bool {
        isJapanese && (name == yokoEncoding || name == tateEncoding)
    }
}

enum UpTeXCharacters {
    // The frozen e-upTeX version is shared by Unicode and EUC-compatible jobs.
    static let versionPrimitives = [
        "ptexversion", "ptexminorversion", "ptexrevision", "epTeXversion", "uptexversion", "uptexrevision"
    ]
    static let primitives = Set(versionPrimitives + [
        "epTeXinputencoding", "yoko", "ifydir", "iftdir", "ifddir", "ifmdir",
        "ifybox", "iftbox", "ifdbox", "ifmbox", "ifjfont", "iftfont", "jfam",
        "xspcode", "inhibitxspcode", "prebreakpenalty", "postbreakpenalty", "jcharwidowpenalty",
        "autoxspacing", "noautoxspacing", "inhibitglue", "xkanjiskip", "autospacing", "noautospacing",
        "jfont", "tfont", "kanjiskip", "kcatcode", "kansujichar", "kansuji",
        "jis", "kuten", "euc", "sjis", "ucs", "toucs", "tojis"
    ])
    static let digits = [12295, 19968, 20108, 19977, 22235, 20116, 20845, 19971, 20843, 20061]

    // Rows consist of a lower bound, a group ID, and its initialization value.
    // Several disjoint ranges can share a single assignable kcatcode register.
    struct Block {
        let first: Int
        let group: Int
        let initial: Int
    }

    private static let blocks: [Block] = {
        let raw = PackageResources.blocks_dat
        return stride(from: 0, to: raw.count, by: 7).map { i in
            let first = (Int(raw[i]) << 24) | (Int(raw[i + 1]) << 16) | (Int(raw[i + 2]) << 8) | Int(raw[i + 3])
            let group = Int(raw[i + 4]) << 8 | Int(raw[i + 5])
            return Block(first: first, group: group, initial: Int(raw[i + 6]))
        }
    }()

    static func block(_ value: Int) -> Block {
        var lower = 0, upper = blocks.count
        while lower + 1 < upper {
            let middle = (lower + upper) / 2
            if blocks[middle].first <= value { lower = middle } else { upper = middle }
        }
        return blocks[lower]
    }

    private static func forward(_ row: Int, _ cell: Int) -> Int {
        guard (33...126).contains(row), (33...126).contains(cell) else { return -1 }
        let offset = 2 * (94 * (row - 33) + cell - 33)
        let raw = PackageResources.jis_dat
        let value = Int(raw[offset]) << 8 | Int(raw[offset + 1])
        return value == 65535 ? -1 : value
    }

    private static let reverse: [Int: Int] = {
        var values: [Int: Int] = [:]
        for row in 33...126 {
            for cell in 33...126 {
                let value = forward(row, cell)
                if value >= 0 { values[value] = row << 8 | cell }
            }
        }
        let raw = PackageResources.aliases_dat
        for i in stride(from: 0, to: raw.count, by: 4) {
            let key = Int(raw[i]) << 8 | Int(raw[i + 1])
            values[key] = Int(raw[i + 2]) << 8 | Int(raw[i + 3])
        }
        return values
    }()

    static func convert(_ value: Int, using command: String) -> Int {
        if command == "ucs" || command == "toucs" { return value }
        if command == "tojis" { return reverse[value] ?? -1 }
        let high = (value >> 8) & 255, low = value & 255
        switch command {
        case "jis": return forward(high, low)
        case "kuten": return forward(high + 32, low + 32)
        case "euc":
            guard (0...65535).contains(value) else { return -1 }
            return forward(high - 128, low - 128)
        case "sjis":
            guard (0...65535).contains(value),
                  (0x81...0x9f).contains(high) || (0xe0...0xef).contains(high),
                  (0x40...0xfc).contains(low), low != 0x7f else { return -1 }
            let row = 2 * (high < 0xa0 ? high - 0x81 : high - 0xc1) + 0x21
            if low >= 0x9f { return forward(row + 1, low - 0x7e) }
            return forward(row, low - (low < 0x7f ? 0x1f : 0x20))
        default: return -1
        }
    }
}

extension EngineJob {
    func japaneseRegisterIndex(_ name: String, depth: Int? = nil) throws -> Int {
        let value = try integer(deferBranchAt: depth)
        if name == "kansujichar" {
            guard (0...9).contains(value) else { throw fail("Japanese numeral index must be in 0...9") }
        } else if engineProfile == .pTeX {
            guard (0...255).contains(value) || PTeXCharacters.convert(value, using: "tojis") >= 0 else {
                throw fail("Invalid pTeX category address")
            }
        } else {
            guard (0...0xffffff).contains(value) else { throw fail("upTeX category address must be in 0...16777215") }
        }
        return value
    }

    func assignJapaneseRegister(_ name: String, global: Bool) throws {
        let index = try japaneseRegisterIndex(name)
        try scanOptionalEquals()
        let value = try integer()
        if name == "kcatcode" {
            guard (15...19).contains(value) else { throw fail("Japanese category must be in 15...19 for upTeX u1.30") }
            let group = engineProfile == .pTeX ? index >> 8 : UpTeXCharacters.block(index).group
            state.categories.japaneseGroups[group] = value
            if global { for i in saved.indices { saved[i].categories.japaneseGroups[group] = value } }
        } else {
            let value = engineProfile == .pTeX ? PTeXCharacters.convert(value, using: "toucs") : value
            guard Unicode.Scalar(value) != nil else { throw fail("Japanese numeral must have a mapped character value") }
            state.japaneseDigits[index] = value
            if global { for i in saved.indices { saved[i].japaneseDigits[index] = value } }
        }
    }

    func expandJapanese(_ name: String, at point: SourcePoint, depth: Int?) throws {
        let value = try integer(deferBranchAt: depth)
        if name == "kansuji" {
            if value < 0 { return }
            let tokens: [TeXToken] = String(value).utf8.map {
                let scalar = Unicode.Scalar(state.japaneseDigits[Int($0) - 48])!
                let inputCategory = state.categories.japaneseCategory(Int(scalar.value))
                let category: Int
                if scalar.value < 128 { category = scalar == " " ? 10 : 12 }
                else { category = inputCategory == 15 ? 18 : inputCategory }
                return TeXToken(symbol: .character(scalar, category), point: point)
            }
            try push(tokens)
        } else {
            try push(symbolList(String(engineProfile == .pTeX ? PTeXCharacters.convert(value, using: name) : UpTeXCharacters.convert(value, using: name)), point))
        }
    }
}
