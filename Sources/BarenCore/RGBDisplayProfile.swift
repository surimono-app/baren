#if os(WASI)
import WASILibc
#elseif canImport(Glibc)
import Glibc
#else
import Darwin
#endif

// PNG only needs a bounded RGB source model because pdfTeX exports its
// samples as DeviceRGB. Imported ICCBased PDF paint additionally needs the
// sRGB primaries and transfer function used by the browser.
// ICC.1, clauses 7-10: https://www.color.org/specification/ICC.1-2022-05.pdf
enum RGBDisplayProfile {
    static func accepts(_ data: [UInt8], requireSRGB: Bool = false) -> Bool {
        guard data.count >= 132, data.count <= 16_384 else { return false }
        func word(_ start: Int) -> UInt32 {
            data[start..<(start + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        guard word(0) == UInt32(data.count), data[8] == 2 || data[8] == 4,
              data[12..<24].elementsEqual("mntrRGB XYZ ".utf8),
              data[36..<40].elementsEqual("acsp".utf8), word(64) <= 3,
              let count = Int(exactly: word(128)), (7...64).contains(count),
              132 + count * 12 <= data.count else { return false }

        if requireSRGB {
            guard data[8] == 2, word(68) == 0xf6d6, word(72) == 0x10000, word(76) == 0xd32d else { return false }
        }
        let xyz: Set<String> = ["wtpt", "rXYZ", "gXYZ", "bXYZ"]
        let curves: Set<String> = ["rTRC", "gTRC", "bTRC"]
        var tags: Set<String> = []
        var ranges: [Range<Int>] = []
        for i in 0..<count {
            let entry = 132 + i * 12
            let name = String(decoding: data[entry..<(entry + 4)], as: UTF8.self)
            guard tags.insert(name).inserted,
                  let offset = Int(exactly: word(entry + 4)), let length = Int(exactly: word(entry + 8)),
                  offset >= 132 + count * 12, offset.isMultiple(of: 4),
                  length >= 8, length <= data.count - offset, word(offset + 4) == 0 else { return false }
            // A single curve may supply all channels. Partial overlaps
            // are never a shared tag.
            let range = offset..<(offset + length)
            guard !ranges.contains(where: { $0 != range && $0.overlaps(range) }) else { return false }
            ranges.append(range)
            let type = data[offset..<(offset + 4)]
            if xyz.contains(name) {
                guard length == 20, type.elementsEqual("XYZ ".utf8) else { return false }
                if requireSRGB {
                    // sRGB v2 D50-adapted colorants, D65 media white, s15Fixed16.
                    let values: [UInt32]
                    switch name {
                    case "rXYZ": values = [0x6fa2, 0x38f5, 0x0390]
                    case "gXYZ": values = [0x6299, 0xb785, 0x18da]
                    case "bXYZ": values = [0x24a0, 0x0f84, 0xb6cf]
                    default: values = [0xf351, 0x10000, 0x116cc]
                    }
                    for i in 0..<3 where word(offset + 8 + 4 * i) != values[i] { return false }
                }
            } else if curves.contains(name) {
                guard length >= 12, type.elementsEqual("curv".utf8),
                      word(offset + 8) <= 4096, length == 12 + Int(word(offset + 8)) * 2 else { return false }
                if requireSRGB {
                    // https://registry.color.org/rgb-registry/srgb
                    guard word(offset + 8) == 1024 else { return false }
                    for j in 0..<1024 {
                        let x = Double(j) / 1023
                        let linear = x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
                        let p = offset + 12 + 2 * j
                        let sample = Int(data[p]) * 256 + Int(data[p + 1])
                        guard sample == Int((65535 * linear).rounded()) else { return false }
                    }
                }
            } else {
                if requireSRGB && name == "chad" { return false }
                switch name {
                case "desc", "cprt", "dscm", "chad", "bkpt", "dmnd", "dmdd", "vued",
                     "view", "lumi", "meas", "tech": break
                default: return false
                }
            }
        }
        return xyz.isSubset(of: tags) && curves.isSubset(of: tags)
    }
}
