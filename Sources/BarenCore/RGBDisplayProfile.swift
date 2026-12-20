// A bounded matrix/TRC monitor profile in an RGB PNG. This only
// identifies the supported source model. pdfTeX uses the samples as
// DeviceRGB, so neither the text tags nor a color transform are executed.
// ICC.1, clauses 7-10: https://www.color.org/specification/ICC.1-2022-05.pdf
enum RGBDisplayProfile {
    static func accepts(_ data: [UInt8]) -> Bool {
        guard data.count >= 132, data.count <= 16_384 else { return false }
        func word(_ start: Int) -> UInt32 {
            data[start..<(start + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        guard word(0) == UInt32(data.count), data[8] == 2 || data[8] == 4,
              data[12..<24].elementsEqual("mntrRGB XYZ ".utf8),
              data[36..<40].elementsEqual("acsp".utf8), word(64) <= 3,
              let count = Int(exactly: word(128)), (7...64).contains(count),
              132 + count * 12 <= data.count else { return false }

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
            } else if curves.contains(name) {
                guard length >= 12, type.elementsEqual("curv".utf8),
                      word(offset + 8) <= 4096, length == 12 + Int(word(offset + 8)) * 2 else { return false }
            } else {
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
