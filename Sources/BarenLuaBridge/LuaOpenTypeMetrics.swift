/// The nominal horizontal metrics of one explicitly supplied OpenType
/// face. This reader never follows a path, decodes outlines or executes
/// font programs. Only the tables used here are checked.
struct LuaOpenTypeMetrics: Sendable {
    private typealias Failure = LuaFontFailure
    private let file: File
    private let map: Map
    private let metrics: Int
    private let metricCount: Int
    let unitsPerEm: Int
    let glyphCount: Int

    // Each reader first bounds its table, then addresses fields within
    // that range. Directory offsets are absolute. Other offsets are
    // relative to their containing table or subtable.
    private struct File: Sendable {
        let bytes: [UInt8]

        func word(_ i: Int) -> Int { Int(bytes[i]) << 8 | Int(bytes[i + 1]) }

        func long(_ i: Int) -> UInt32 {
            UInt32(word(i)) << 16 | UInt32(word(i + 2))
        }

        func offset(_ i: Int) throws -> Int {
            guard let value = Int(exactly: long(i)) else { throw Failure.invalidMetrics }
            return value
        }

        func directory() throws -> [UInt32: Range<Int>] {
            guard bytes.count >= 12 else { throw Failure.invalidMetrics }
            let count = word(4)
            guard (1...128).contains(count), bytes.count >= 12 + 16 * count else {
                throw Failure.invalidMetrics
            }
            guard long(0) == 0x0001_0000 || long(0) == 0x4F54_544F else {
                throw Failure.unsupportedFace
            }
            var tables: [UInt32: Range<Int>] = [:]
            for i in 0..<count {
                let p = 12 + 16 * i
                let tag = long(p)
                let start = try offset(p + 8)
                let length = try offset(p + 12)
                guard tables[tag] == nil, start >= 12 + count * 16,
                      start <= bytes.count, length <= bytes.count - start else {
                    throw Failure.invalidMetrics
                }
                tables[tag] = start..<(start + length)
            }
            // A variation axis can change the advance of even a nominal glyph.
            for tag: UInt32 in [0x6676_6172, 0x4856_4152, 0x4346_4632] { // fvar HVAR CFF2
                if tables[tag] != nil { throw Failure.unsupportedFace }
            }
            return tables
        }
    }

    init(bytes: [UInt8], checkpoint: () throws -> Void) throws {
        try checkpoint()
        let data = File(bytes: bytes)
        let tables = try data.directory()
        func table(_ tag: UInt32, _ minimum: Int) throws -> Range<Int> {
            guard let range = tables[tag], range.count >= minimum else { throw Failure.invalidMetrics }
            return range
        }
        let head = try table(0x6865_6164, 54).lowerBound
        let hhea = try table(0x6868_6561, 36).lowerBound
        let maxp = try table(0x6D61_7870, 6).lowerBound
        let cmap = try table(0x636D_6170, 4)
        let em = data.word(head + 18)
        let count = data.word(maxp + 4)
        let widths = data.word(hhea + 34)
        guard data.long(head + 12) == 0x5F0F_3CF5, (16...16384).contains(em),
              count > 0, widths > 0, widths <= count, data.word(hhea + 32) == 0 else {
            throw Failure.invalidMetrics
        }
        file = data
        unitsPerEm = em
        glyphCount = count
        metricCount = widths
        metrics = try table(0x686D_7478, widths * 4 + (count - widths) * 2).lowerBound // hmtx
        map = try Map.read(data, cmap, count, checkpoint)
        try checkpoint()
    }

    func advance(_ glyph: Int) -> Int? {
        guard (0..<glyphCount).contains(glyph) else { return nil }
        return file.word(metrics + 4 * min(glyph, metricCount - 1))
    }

    func glyph(_ scalar: Unicode.Scalar) -> Int? {
        let slot = map.lookup(Int(scalar.value), file)
        return slot == 0 ? nil : slot
    }

    private enum Map: Sendable {
        case segments(Int, Int)
        case groups(Int, Int, constant: Bool)
        case trimmed(Int, Range<Int>)

        static func read(_ file: File, _ table: Range<Int>, _ glyphs: Int,
                         _ checkpoint: () throws -> Void) throws -> Map {
            let base = table.lowerBound
            let count = file.word(base + 2)
            guard file.word(base) == 0, (1...64).contains(count), table.count >= 4 + count * 8 else {
                throw Failure.invalidMetrics
            }
            // Harf mode uses a Windows Symbol map even when the face has
            // a full Unicode map. Only direct entries are nominal metrics.
            // Remapping low bytes into the private use area is a shaping step.
            // Choose the record before interpreting the subtable format.
            // Falling back to another encoding can silently change the text.
            let preference = [(3, 0), (3, 10), (0, 6), (0, 4), (3, 1), (0, 3)]
            for (platform, encoding) in preference {
                for i in 0..<count {
                    let record = base + 4 + i * 8
                    guard file.word(record) == platform && file.word(record + 2) == encoding else { continue }
                    let offset = try file.offset(record + 4)
                    guard offset >= 4 + 8 * count, offset <= table.count - 2 else { throw Failure.invalidMetrics }
                    let start = base + offset
                    let format = file.word(start)
                    let available = start..<table.upperBound
                    if platform == 3 && encoding == 0 && format != 4 { throw Failure.unsupportedMap }
                    switch format {
                    case 4: return try readSegments(file, available, glyphs, checkpoint)
                    case 6, 10: return try readTrimmed(file, available, glyphs, checkpoint)
                    case 12, 13: return try readGroups(file, available, glyphs, checkpoint)
                    default: throw Failure.unsupportedMap
                    }
                }
            }
            throw Failure.unsupportedMap
        }

        // A trimmed table assigns one glyph ID to each code in a single
        // interval. The short header uses 16-bit fields and BMP codes.
        private static func readTrimmed(_ f: File, _ range: Range<Int>, _ glyphs: Int,
                                        _ checkpoint: () throws -> Void) throws -> Map {
            let p = range.lowerBound
            let short = f.word(p) == 6
            let header = short ? 10 : 20
            guard range.count >= header, short || f.word(p + 2) == 0 else { throw Failure.invalidMetrics }
            let length = short ? f.word(p + 2) : try f.offset(p + 4)
            let first = short ? f.word(p + 6) : try f.offset(p + 12)
            let count = short ? f.word(p + 8) : try f.offset(p + 16)
            let limit = short ? 0x10000 : 0x110000
            guard length >= header, length <= range.count,
                  first < limit, count <= limit - first, count <= (length - header) / 2 else {
                throw Failure.invalidMetrics
            }
            let start = p + header
            for i in 0..<count {
                if i % 256 == 0 { try checkpoint() }
                guard f.word(start + i * 2) < glyphs else { throw Failure.invalidMetrics }
            }
            return .trimmed(start, first..<(first + count))
        }

        // Format 12 maps consecutive scalars to consecutive glyphs. Format
        // 13 assigns the same glyph to the entire group. Check the largest
        // glyph in each group without enumerating the Unicode space.
        private static func readGroups(_ f: File, _ range: Range<Int>, _ glyphs: Int,
                                       _ checkpoint: () throws -> Void) throws -> Map {
            let p = range.lowerBound
            let constant = f.word(p) == 13
            guard range.count >= 16, f.word(p + 2) == 0 else { throw Failure.invalidMetrics }
            let length = try f.offset(p + 4)
            let count = try f.offset(p + 12)
            guard (1...65536).contains(count), length >= 16 + count * 12, length <= range.count else {
                throw Failure.invalidMetrics
            }
            var previous = -1
            for i in 0..<count {
                if i % 256 == 0 { try checkpoint() }
                let offset = p + 16 + i * 12
                let first = try f.offset(offset)
                let last = try f.offset(offset + 4)
                let id = try f.offset(offset + 8)
                guard previous < first, first <= last, last <= 0x10FFFF,
                      id < glyphs, constant || last - first < glyphs - id else { throw Failure.invalidMetrics }
                previous = last
            }
            return .groups(p + 16, count, constant: constant)
        }

        // Format 4 has four parallel arrays, with optional glyphs after
        // them. A nonzero idRangeOffset is relative to its own address.
        private static func readSegments(_ f: File, _ range: Range<Int>, _ glyphs: Int,
                                         _ checkpoint: () throws -> Void) throws -> Map {
            let p = range.lowerBound
            guard range.count >= 16 else { throw Failure.invalidMetrics }
            let length = f.word(p + 2)
            let twice = f.word(p + 6)
            guard twice > 0, twice % 2 == 0, length >= 16 + 4 * twice, length <= range.count,
                  f.word(p + 14 + twice) == 0 else { throw Failure.invalidMetrics }
            let base = p + 14
            var previous = -1
            for i in 0..<(twice / 2) {
                if i % 256 == 0 { try checkpoint() }
                let endWord = base + i * 2
                let first = f.word(endWord + 2 + twice)
                let last = f.word(endWord)
                guard previous < first, first <= last else { throw Failure.invalidMetrics }
                previous = last
                let position = endWord + 2 + 3 * twice
                let offset = f.word(position)
                if offset != 0 {
                    guard offset % 2 == 0, position + offset >= p + 16 + 4 * twice,
                          position + offset + 2 * (last - first + 1) <= p + length else {
                        throw Failure.invalidMetrics
                    }
                }
                // A format 4 terminator may carry an arbitrary delta
                // without mapping a character. Keep all checks on offsets
                // and glyph arrays, including an array-backed terminator.
                if first == 0xFFFF && offset == 0 { continue }
                // Segments are disjoint, so even a large range takes at most
                // 65536 checks in total. Glyph zero denotes a missing scalar.
                for code in first...last {
                    if code % 256 == 0 { try checkpoint() }
                    guard segmentGlyph(f, code, first, position, twice) < glyphs else {
                        throw Failure.invalidMetrics
                    }
                }
            }
            guard previous == 0xFFFF else { throw Failure.invalidMetrics }
            return .segments(base, twice / 2)
        }

        private static func segmentGlyph(_ f: File, _ code: Int, _ first: Int,
                                         _ position: Int, _ twice: Int) -> Int {
            let offset = f.word(position)
            let delta = f.word(position - twice)
            if offset == 0 { return (code + delta) & 0xFFFF }
            let slot = f.word(position + offset + 2 * (code - first))
            return slot == 0 ? 0 : (slot + delta) & 0xFFFF
        }

        func lookup(_ code: Int, _ f: File) -> Int {
            switch self {
            case let .trimmed(start, codes):
                guard codes.contains(code) else { return 0 }
                return f.word(start + 2 * (code - codes.lowerBound))
            case let .groups(base, count, constant):
                var low = 0, high = count
                while low < high {
                    let mid = (low + high) / 2
                    let p = base + 12 * mid
                    let first = Int(f.long(p))
                    if code < first { high = mid }
                    else if code > Int(f.long(p + 4)) { low = mid + 1 }
                    else { return Int(f.long(p + 8)) + (constant ? 0 : code - first) }
                }
            case let .segments(base, count):
                guard code <= 0xFFFF else { return 0 }
                var low = 0, high = count
                while low < high {
                    let mid = (low + high) / 2
                    let p = base + 2 * mid
                    let first = f.word(p + 2 + 2 * count)
                    if code < first { high = mid }
                    else if code > f.word(p) { low = mid + 1 }
                    else if first == 0xFFFF { return 0 }
                    else { return Self.segmentGlyph(f, code, first, p + 2 + 6 * count, 2 * count) }
                }
            }
            return 0
        }
    }
}
