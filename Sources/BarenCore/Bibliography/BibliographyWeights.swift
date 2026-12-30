#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

/// Non-ignorable DUCET 13.0, for already decomposed bibliography fields.
/// There is no call to a system collator. See Notices/Unicode/README.md.
enum BibliographyWeights {
    struct Element: Equatable {
        let primary: UInt16
        let secondary: UInt16
        let tertiary: UInt16
        let fourth: UInt16

        init(_ p: UInt16, _ s: UInt16, _ t: UInt16, _ q: UInt16 = 0) {
            primary = p
            secondary = s
            tertiary = t
            fourth = q
        }
    }

    enum Match {
        case one(Element)
        case two(Element, Element)
        case three(Element, Element, Element)
        case pool(start: Int, length: Int)

        func apply(_ append: (Element) throws -> Void) rethrows {
            switch self {
            case .one(let a): try append(a)
            case .two(let a, let b):
                try append(a)
                try append(b)
            case .three(let a, let b, let c):
                try append(a)
                try append(b)
                try append(c)
            case .pool(let start, let length):
                for i in start..<(start + length) {
                    let p = poolOffset + i * 5
                    try append(Element(short(p), short(p + 2), UInt16(bytes[p + 4])))
                }
            }
        }
    }

    // Read the immutable table in place. Only the first use pays the cost
    // of converting the Swift source representation to bytes.
    private static let bytes: [UInt8] = {
        guard let data = Data(base64Encoded: CollationData.encoded),
              data.count == CollationData.byteCount else { return [] }
        return Array(data)
    }()
    static var available: Bool { bytes.count == CollationData.byteCount }
    private static let sequenceOffset = CollationData.ranges * 12
    private static let poolOffset = sequenceOffset + CollationData.contractions * 11

    // Explicit little-endian reads also handle the 11-byte and 5-byte
    // records, whose fields can start at odd offsets.
    private static func short(_ i: Int) -> UInt16 {
        UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
    }

    private static func word(_ i: Int) -> UInt32 {
        UInt32(short(i)) | (UInt32(short(i + 2)) << 16)
    }

    static func single(_ scalar: UInt32) -> Match {
        var low = 0, high = CollationData.ranges
        while low < high {
            let mid = low + (high - low) / 2
            if word(mid * 12) <= scalar { low = mid + 1 }
            else { high = mid }
        }
        if low > 0 {
            let offset = (low - 1) * 12
            let delta = scalar - word(offset)
            if delta < short(offset + 4) {
                let first = short(offset + 6), count = bytes[offset + 11]
                if count != 0 { return .pool(start: Int(first), length: Int(count)) }
                return .one(Element(first + UInt16(delta), short(offset + 8), UInt16(bytes[offset + 10])))
            }
        }
        return implicit(scalar)
    }

    static func sequence(_ a: UInt32, _ b: UInt32, _ c: UInt32 = 0) -> Match? {
        guard b != 0 else { return nil }
        let key = UInt64(a) << 42 | UInt64(b) << 21 | UInt64(c)
        var low = 0, high = CollationData.contractions
        while low < high {
            let mid = low + (high - low) / 2
            let i = sequenceOffset + 11 * mid
            let value = UInt64(word(i)) | (UInt64(word(i + 4)) << 32)
            if value < key { low = mid + 1 }
            else if key < value { high = mid }
            else { return .pool(start: Int(short(i + 8)), length: Int(bytes[i + 10])) }
        }
        return nil
    }

    /// UTS #10 rev. 43, table 16. Only assigned characters of the specified
    /// blocks use the script-specific weights. The target Perl collator also
    /// emits the low word of the code point at level four for each element.
    private static func implicit(_ n: UInt32) -> Match {
        let lead: UInt32, trail: UInt32
        switch n {
        case 0x17000...0x187F7, 0x18800...0x18AFF, 0x18D00...0x18D08:
            lead = 0xFB00
            trail = n - 0x17000
        case 0x1B170...0x1B2FB:
            lead = 0xFB01
            trail = n - 0x1B170
        case 0x18B00...0x18CD5:
            lead = 0xFB02
            trail = n - 0x18B00
        case 0x4E00...0x9FFC, 0xFA0E...0xFA0F, 0xFA11, 0xFA13...0xFA14, 0xFA1F, 0xFA21,
             0xFA23...0xFA24, 0xFA27...0xFA29:
            lead = 0xFB40 + (n >> 15)
            trail = n & 0x7FFF
        case 0x3400...0x4DBF, 0x20000...0x2A6DD, 0x2A700...0x2B734, 0x2B740...0x2B81D,
             0x2B820...0x2CEA1, 0x2CEB0...0x2EBE0, 0x30000...0x3134A:
            lead = 0xFB80 + (n >> 15)
            trail = n & 0x7FFF
        default:
            lead = 0xFBC0 + (n >> 15)
            trail = n & 0x7FFF
        }
        let fourth = UInt16(truncatingIfNeeded: n)
        return .two(Element(UInt16(lead), 0x20, 2, fourth), Element(UInt16(trail | 0x8000), 0, 0, fourth))
    }
}
