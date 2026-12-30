/// Japanese bibliography keys for canonically decomposed fields. This
/// orders written forms. Callers with a reading can pass it as a sort field.
enum BibliographyJapanese {
    private typealias Element = BibliographyWeights.Element
    typealias Match = BibliographyWeights.Match

    // Reuse the original JIS X 0208 rows. The TeX input converter also
    // accepts aliases, which would rank some unrelated scalars as Han.
    // Unassigned cells (including the gap in row 47) take no position.
    private static let jisRank: [UInt16] = {
        let map = PackageResources.jis_dat
        var ranks = [UInt16](repeating: 0, count: 0xA000 - 0x4E00)
        var rank: UInt16 = 0x8000
        for cell in (15 * 94)..<(84 * 94) {
            let n = Int(map[2 * cell]) << 8 | Int(map[2 * cell + 1])
            if (0x4E00..<0xA000).contains(n) {
                ranks[n - 0x4E00] = rank
                rank += 1
            }
        }
        return ranks
    }()

    static func isKana(_ n: UInt32) -> Bool {
        switch n {
        case 0x3041...0x3096, 0x30A1...0x30FA, 0x31F0...0x31FF, 0xFF66...0xFF6F, 0xFF71...0xFF9D:
            return true
        default: return false
        }
    }

    static func single(_ scalar: UInt32) -> Match {
        switch scalar {
        case 0x4E00...0x9FFF:
            let rank = jisRank[Int(scalar) - 0x4E00]
            if rank != 0 { return .one(Element(rank, 0x20, 2, UInt16(scalar))) }
        case 0x309D, 0x30FD:
            return .one(Element(0x1F61, 0x20, 2, scalar == 0x309D ? 1 : 2))
        // Keep the reference collator's two exceptions to width folding.
        case 0xFF3C: return BibliographyWeights.single(0x27)
        case 0xFFE3: return BibliographyWeights.single(0x20)
        case 0x3000, 0xFF01...0xFF9F, 0xFFE0...0xFFE6, 0xFFE8...0xFFEE, 0x3041...0x3096, 0x30A1...0x30FA:
            let base = BibliographyWeights.single(scalar)
            guard case .one(let w) = base else { return base }
            if isKana(scalar) {
                let small = w.tertiary == 0xD || w.tertiary == 0xF || w.tertiary == 0x10
                return .one(Element(w.primary, w.secondary, small ? 0xF : 0x11, scalar < 0x30A1 ? 1 : 2))
            }
            return .one(Element(w.primary, w.secondary, (0xFF21...0xFF3A).contains(scalar) ? 8 : 2))
        default: break
        }
        return BibliographyWeights.single(scalar)
    }

    // DUCET's kana primaries follow the vowel rows, with a gap after U
    // and missing columns in the Y and W rows.
    private static func vowel(_ p: UInt16) -> UInt16? {
        switch p {
        case 0x42DA...0x42DF: return p
        case 0x42E0...0x42FD, 0x4301...0x4307:
            let row: UInt16 = p < 0x4301 ? 0x42E0 : 0x4301
            let column = (p - row) % 5
            return 0x42DA + column + (column >= 3 ? 1 : 0)
        case 0x42FE: return 0x42DA
        case 0x42FF: return 0x42DC
        case 0x4308: return 0x42DE
        case 0x4300, 0x4309: return 0x42DF
        default: return nil
        }
    }

    // Only combinations with a voiced or semi-voiced spelling in
    // the reference participate in three-scalar contractions.
    private static func voicing(_ n: UInt32, _ mark: UInt32, _ w: Element) -> Element? {
        guard w.tertiary == 0x11 else { return nil }
        let half = n >= 0xFF66
        let ha = (0x42F4...0x42F8).contains(w.primary)
        if mark == (half ? 0xFF9F : 0x309A) && ha { return Element(0, 0x38, 2) }
        guard mark == (half ? 0xFF9E : 0x3099) else { return nil }
        let wa = n >= 0x30A1 && (0x4306...0x4309).contains(w.primary)
        guard ha || wa || w.primary == 0x42DC || (0x42E0...0x42EE).contains(w.primary) else { return nil }
        return Element(0, 0x37, 2)
    }

    static func sequence(_ first: UInt32, _ second: UInt32, _ third: UInt32) -> Match? {
        let mark = third == 0 ? second : third
        let length = mark == 0x30FC || (mark == 0xFF70 && first >= 0xFF66)
        let iteration = mark == (first < 0x30A1 ? 0x309D : 0x30FD)
        guard length || iteration, isKana(first), case .one(let kana) = single(first) else { return nil }
        let suffix: Element
        if length {
            guard let p = vowel(kana.primary) else { return nil }
            suffix = Element(p, 0x20, 7, 2)
        } else {
            suffix = Element(kana.primary, 0x20, 0x10, 2)
        }
        if third == 0 { return .two(kana, suffix) }
        guard let accent = voicing(first, second, kana) else { return nil }
        return .three(kana, accent, suffix)
    }
}
