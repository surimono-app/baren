/// Tailoring for NFD bibliography fields. The language-specific rules
/// take precedence over the default table. See Notices/Unicode/README.md.
enum BibliographyCollation {
    case standard
    case spanish
    case swedish
    case japanese

    typealias Match = BibliographyWeights.Match
    private typealias Element = BibliographyWeights.Element

    func canContract(_ first: UInt32) -> Bool {
        switch self {
        case .standard: break
        case .japanese:
            if BibliographyJapanese.isKana(first) { return true }
        case .spanish:
            if first == 0x4E || first == 0x6E { return true }
        case .swedish:
            switch first {
            case 0x41, 0x61, 0x44, 0x64, 0x45, 0x65, 0x4F, 0x6F, 0x55, 0x75: return true
            default: break
            }
        }
        return CollationData.canContract(first)
    }

    func sequence(_ first: UInt32, _ second: UInt32, _ third: UInt32 = 0) -> Match? {
        if self == .japanese {
            if let match = BibliographyJapanese.sequence(first, second, third) { return match }
        } else if third == 0, let match = tailoredPair(first, second) {
            return match
        }
        return BibliographyWeights.sequence(first, second, third)
    }

    // Only ASCII starters participate in these contractions. Preserve
    // case at level three, including when an intervening mark was skipped.
    private func tailoredPair(_ first: UInt32, _ mark: UInt32) -> Match? {
        guard (65...90).contains(first) || (97...122).contains(first) else { return nil }
        let lower = first | 0x20
        let t: UInt16 = first == lower ? 2 : 8
        switch self {
        case .standard, .japanese: return nil
        case .spanish:
            guard lower == 0x6E, mark == 0x303 else { return nil }
            return .one(Element(0x2119, 0x20, t)) // ñ follows n
        case .swedish:
            switch (lower, mark) {
            case (0x64, 0x335): return .one(Element(0x1FEB, 0x21, t)) // đ after d
            case (0x75, 0x308): return .one(Element(0x2270, 0x21, t)) // ü after y
            case (0x75, 0x30B): return .one(Element(0x2270, 0x22, t)) // ű
            case (0x61, 0x30A): return .one(Element(0x22FB, 0x20, t)) // å after z
            case (0x61, 0x308): return .one(Element(0x22FC, 0x20, t)) // ä
            case (0x65, 0x328): return .one(Element(0x22FC, 0x22, t)) // ę after æ
            case (0x6F, 0x308): return .one(Element(0x22FD, 0x20, t)) // ö
            case (0x6F, 0x338): return .one(Element(0x22FD, 0x21, t)) // ø
            case (0x6F, 0x30B): return .one(Element(0x22FD, 0x22, t)) // ő
            case (0x6F, 0x302): return .one(Element(0x22FD, 0x24, t)) // ô after œ
            default: return nil
            }
        }
    }

    func single(_ scalar: UInt32) -> Match {
        if self == .japanese { return BibliographyJapanese.single(scalar) }
        if self == .swedish {
            // These letters survive canonical decomposition. This profile
            // gives v and w a shared primary and expands thorn to th.
            switch scalar {
            case 0x57, 0x77:
                return .one(Element(0x2247, 0x21, scalar == 0x57 ? 8 : 2))
            case 0x110, 0x111:
                return .one(Element(0x1FEB, 0x21, scalar == 0x110 ? 8 : 2))
            case 0xD0, 0xF0, 0x1DD9:
                return .one(Element(0x1FEB, 0x22, scalar == 0xD0 ? 8 : 2))
            case 0xDE, 0xFE:
                let t: UInt16 = scalar == 0xDE ? 9 : 3
                return .two(Element(0x21F7, 0x20, t), Element(0x2075, 0x20, t))
            case 0xC6, 0xE6, 0x1DD4:
                return .one(Element(0x22FC, 0x21, scalar == 0xC6 ? 8 : 2))
            case 0x1D2D:
                return .one(Element(0x22FC, 0x21, 0x14))
            case 0xD8, 0xF8:
                return .one(Element(0x22FD, 0x21, scalar == 0xD8 ? 8 : 2))
            case 0x152, 0x153:
                return .one(Element(0x22FD, 0x23, scalar == 0x152 ? 8 : 2))
            default: break
            }
        }
        return BibliographyWeights.single(scalar)
    }
}
