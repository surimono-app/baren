// Scalar assignments made by the XeTeX formats are independent of
// expl3's string case conversion and the input line normalizer. Use the
// same immutable tables on every host, including Wasm.
enum XeCharacterFormat: Sendable {
    // These are character tables only. They do not load a TeX format
    // image or provide the macros and fonts of a complete format.
    case plain, latex
    private static func properties(_ code: UInt32) -> UInt32 {
        let table = XeCharacterTables.boundaries
        // The first run begins at zero. Find the last start <= code.
        var low = 0, high = table.count
        while high - low > 1 {
            let mid = (low + high) / 2
            if table[mid] >> 3 <= code { low = mid }
            else { high = mid }
        }
        return table[low] & 7
    }

    static func wideCategory(_ code: UInt32) -> Int {
        properties(code) & 1 != 0 ? 11 : 12
    }

    func category(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case 1 where self == .plain: return 8
        case 11 where self == .plain: return 7
        case 0...8, 11, 14...31: return self == .latex ? 15 : baseCategory(scalar)
        case 12: return 13
        case 173 where self == .latex: return 13
        case 0...127: return baseCategory(scalar)
        default: return Self.wideCategory(scalar.value)
        }
    }

    func caseCode(_ code: Int, upper: Bool) -> Int {
        if code < 128 {
            switch code {
            case 1 where self == .plain && !upper: return 13
            case 45 where self == .latex && !upper: return code
            case 65...90: return upper ? code : code + 32
            case 97...122: return upper ? code - 32 : code
            default: return 0
            }
        }
        guard code <= 0x10FFFF else { return 0 }
        let key = UInt32(code)
        let table = XeCharacterTables.cases
        var low = 0, high = table.count / 3
        while low < high {
            let mid = (low + high) / 2
            let index = mid * 3
            if table[index] == key { return Int(table[index + (upper ? 2 : 1)]) }
            if table[index] < key { low = mid + 1 }
            else { high = mid }
        }
        return Self.properties(key) & 1 != 0 ? code : 0
    }

    static func spaceFactor(_ code: UInt32) -> Int {
        if code < 128 { return code == 125 ? 0 : defaultSpaceFactorCode(code) }
        let flags = properties(code)
        if flags & 2 != 0 { return 999 }
        if flags & 4 != 0 { return 0 }
        return 1000
    }
}
