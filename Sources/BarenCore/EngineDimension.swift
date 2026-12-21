#if os(WASI)
import FoundationEssentials
#else
import Foundation
#endif

// TeX rounds the decimal fraction in binary fixed point before converting the
// unit. A floating-point conversion of 2.54 cm can differ by one sp.
func texDimension(_ input: String, trueMagnification mag: Int64 = 1000, japaneseUnits: Bool = false) -> Int64? {
    let s = trimTeXWhitespace(input[...], includeNewlines: true)
    let chars = Array(s.utf8)
    var sign: Int64 = 1
    var i = 0
    while i < chars.count && (chars[i] == 43 || chars[i] == 45) {
        if chars[i] == 45 { sign = -sign }
        i += 1
    }
    var integer: Int64 = 0
    let start = i
    while i < chars.count && (48...57).contains(chars[i]) {
        integer = integer * 10 + Int64(chars[i] - 48)
        if integer > 2_147_483_647 { return nil }
        i += 1
    }
    let hasInteger = i > start
    var fracDigits: ArraySlice<UInt8> = []
    let hasPoint = i < chars.count && (chars[i] == 46 || chars[i] == 44)
    if hasPoint {
        i += 1
        let startFraction = i
        while i < chars.count && (48...57).contains(chars[i]) { i += 1 }
        fracDigits = chars[startFraction..<min(i, startFraction + 17)]
    }
    guard hasInteger || hasPoint else { return nil }
    while i < chars.count && chars[i] == 32 { i += 1 }
    let spelling = String(decoding: chars[i...], as: UTF8.self)
    let unit = japaneseUnits && (spelling == "Q" || spelling == "H") ? spelling : spelling.lowercased()
    guard (1...32768).contains(mag) else { return nil }
    if unit == "sp", mag == 1000 { return integer <= 1_073_741_823 ? sign * integer : nil }
    let ratio: (Int64, Int64)
    switch unit {
    case "pt","sp": ratio = (1,1)
    case "in": ratio = (7227,100)
    case "pc": ratio = (12,1)
    case "bp": ratio = (7227,7200)
    case "cm": ratio = (7227,254)
    case "mm": ratio = (7227,2540)
    case "Q","H": ratio = (7227,10160)
    case "dd": ratio = (1238,1157)
    case "cc": ratio = (14856,1157)
    default: return nil
    }
    var f: Int64 = 0
    for digit in fracDigits.reversed() { f = (f + Int64(digit - 48) * 131072) / 10 }
    f = (f + 1) / 2
    // TeX truncates the magnification conversion before applying the
    // physical unit ratio; converting a rounded sp length afterwards differs.
    let unscaled = integer * 65536 + f
    let coefficient = mag == 1000 ? unscaled : (unscaled * 1000) / mag
    if unit == "sp" {
        let raw = coefficient / 65536
        return raw <= 1_073_741_823 ? raw * sign : nil
    }
    guard coefficient <= (1_073_741_824 * ratio.1 - 1) / ratio.0 else { return nil }
    let raw = coefficient * ratio.0 / ratio.1
    return raw <= 1_073_741_823 ? raw * sign : nil
}

enum DimensionRegister {
    case box(Int, BoxDimension)
    case numbered(Int)
    case named(String)
}

extension EngineJob {
    func setMagnification(_ value: Int64, global: Bool) throws {
        guard (-2_147_483_647...2_147_483_647).contains(value) else { throw fail("Magnification integer overflow") }
        state.magnification = value
        if global { for i in saved.indices { saved[i].magnification = value } }
    }

    func effectiveMagnification() throws -> Int64 {
        let mag = state.magnification
        guard (1...32768).contains(mag) else { throw fail("Illegal magnification") }
        guard fixedMagnification == nil || fixedMagnification == mag else { throw fail("Incompatible magnification") }
        fixedMagnification = mag
        return mag
    }

    func setDimension(_ register: DimensionRegister, _ value: Int64, global: Bool) throws {
        switch register {
        case .box(let index, let part):
            guard index != observedOutputBox?.register else { throw fail("Changing a pending output box is unsupported") }
            guard index != packedFloatRegister else { throw fail("Changing a pending float box is unsupported") }
            guard var box = state.boxes[index] else { return }
            guard abs(value) <= 1_073_741_823 else { throw fail("Box dimension overflow") }
            box[part] = value
            state.boxes[index] = box
            // TeX changes the existing box node. Any saved reference to that
            // same node sees the new dimensions when its scope is restored.
            for i in saved.indices {
                for old in Array(saved[i].boxes.keys) where saved[i].boxes[old]?.id == box.id {
                    saved[i].boxes[old]?[part] = value
                }
            }
        case .named(let name): try setDimension(name, value, global: global)
        case .numbered(let index):
            if let name = Self.formatDimensions[index] { try setDimension(name, value, global: global); return }
            guard abs(value) <= 1_073_741_823 else { throw fail("Dimension overflow") }
            state.numberedDimensions[index] = value
            if global { for i in saved.indices { saved[i].numberedDimensions[index] = value } }
        }
    }
}

enum LengthRegister {
    case dimension(DimensionRegister)
    case glue(GlueRegister)
}
