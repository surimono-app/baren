/// The horizontal pLaTeX profile reads UTF-8 input using the EUC internal
/// character representation of the pinned e-pTeX format. DVI/JFM uses JIS row
/// and cell values, independently of whether a row/cell has a Unicode mapping.
enum PTeXCharacters {
    static let primitives: Set<String> = ["kchar", "kchardef", "ptexversion", "ptexminorversion", "ptexrevision",
                                           "uptexversion", "uptexrevision", "epTeXversion"]
    static func internalCode(_ unicode: Int) -> Int {
        let jis = UpTeXCharacters.convert(unicode, using: "tojis")
        return jis < 0 ? -1 : jis + 0x8080
    }

    static func initialCategory(_ row: Int) -> Int {
        if row >= 0xae { return 16 }
        if (0xa3...0xa6).contains(row) { return 17 }
        return 18
    }

    static func convert(_ value: Int, using command: String) -> Int {
        if command == "ucs" { return internalCode(value) }
        if command == "euc" { return value > 0 ? value : -1 }
        guard (0...65535).contains(value) else { return -1 }
        let high = value >> 8, low = value & 255
        switch command {
        case "jis":
            guard (33...126).contains(high), (33...126).contains(low) else { return -1 }
            return value + 0x8080
        case "kuten":
            guard (1...94).contains(high), (1...94).contains(low) else { return -1 }
            return value + 0xa0a0
        case "sjis":
            guard (0x81...0x9f).contains(high) || (0xe0...0xef).contains(high),
                  (0x40...0xfc).contains(low), low != 0x7f else { return -1 }
            let row = 2 * (high < 0xa0 ? high - 0x81 : high - 0xc1) + 0xa1
            if low >= 0x9f { return (row + 1) << 8 | (low - 0x7e + 0x80) }
            return row << 8 | (low - (low < 0x7f ? 0x1f : 0x20) + 0x80)
        case "tojis", "toucs":
            guard (0xa1...0xfe).contains(high), (0xa1...0xfe).contains(low) else { return -1 }
            let jis = value - 0x8080
            if command == "tojis" { return jis }
            // ptexenc's UTF-8/EUC table uses the Windows-compatible form of
            // these three positions. Both Unicode spellings map back to JIS.
            switch jis {
            case 0x2141: return 0xff5e
            case 0x2142: return 0x2225
            case 0x215d: return 0xff0d
            default: return UpTeXCharacters.convert(jis, using: "jis")
            }
        default: return -1
        }
    }
}

extension EngineJob {
    func emitPTeXCode(_ code: Int, at point: SourcePoint) throws {
        guard let scalar = Unicode.Scalar(PTeXCharacters.convert(code, using: "toucs")) else {
            throw fail("Unmapped pTeX Japanese glyph code " + String(code))
        }
        try emitJapanese(scalar, at: point)
    }
}
