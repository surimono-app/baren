// Bounded RFC 1950/1951 decoder shared by the host and WebAssembly.
// Scanlines require an exact size. Metadata has a separate upper bound.
struct PNGInflate {
    private let bytes: [UInt8]
    private let bitLimit: Int
    private let window: Int
    private var bitIndex = 16
    private var work = 0

    init(_ data: [UInt8]) throws {
        guard data.count >= 7, data.count <= ProjectInputs.fileLimit,
              data[0] & 15 == 8, data[0] >> 4 <= 7,
              data[1] & 32 == 0, (Int(data[0]) * 256 + Int(data[1])) % 31 == 0 else {
            throw BarenError("Unsupported or invalid PNG compression header")
        }
        bytes = data
        bitLimit = (data.count - 4) * 8
        window = 1 << (Int(data[0] >> 4) + 8)
    }

    private mutating func bits(_ count: Int) throws -> Int {
        guard bitIndex + count <= bitLimit else { throw BarenError("Truncated PNG compressed data") }
        let start = bitIndex >> 3
        let position = bitIndex & 7
        bitIndex += count
        // At most 16 bits, possibly straddling three bytes. The four-byte
        // checksum is present, and the bit limit excludes all of it.
        var word = Int(bytes[start])
        if count + position > 8 { word |= Int(bytes[start + 1]) << 8 }
        if count + position > 16 { word |= Int(bytes[start + 2]) << 16 }
        return (word >> position) & ((1 << count) - 1)
    }

    private mutating func checkWork() throws {
        work += 1
        if work.isMultiple(of: 1024) { try JobDeadline.check() }
    }

    private struct Alphabet {
        let counts: [Int]
        let symbols: [Int]
        // Indexed by the next nine stream bits. An entry holds the symbol
        // and its code length, or zero when the code is longer or unassigned.
        private let short: [UInt16]
        private static let shortBits = 9

        init(_ lengths: [Int], complete: Bool = false, allowEmpty: Bool = false) throws {
            let longest = lengths.max() ?? 0
            guard longest > 0 || allowEmpty else { throw BarenError("Missing PNG Huffman codes") }
            var counts = [Int](repeating: 0, count: longest + 1)
            for length in lengths where length > 0 { counts[length] += 1 }
            var space = 1
            var symbols: [Int] = []
            // Canonical codes are ordered by length, then alphabet index.
            for length in counts.indices.dropFirst() {
                space = space * 2 - counts[length]
                guard space >= 0 else { throw BarenError("Oversubscribed PNG Huffman table") }
                for index in lengths.indices where lengths[index] == length { symbols.append(index) }
            }
            guard space == 0 || (!complete && longest <= 1) else {
                throw BarenError("Incomplete PNG Huffman table")
            }
            self.counts = counts
            self.symbols = symbols

            var short = [UInt16](repeating: 0, count: 1 << Self.shortBits)
            var code = 0, position = 0
            for length in counts.indices.dropFirst().prefix(Self.shortBits) {
                code <<= 1
                for symbol in symbols[position..<(position + counts[length])] {
                    // A code is sent from its most significant bit.
                    var index = 0
                    for bit in 0..<length where code >> bit & 1 != 0 { index |= 1 << (length - 1 - bit) }
                    while index < short.count {
                        short[index] = UInt16(symbol << 4 | length)
                        index += 1 << length
                    }
                    code += 1
                }
                position += counts[length]
            }
            self.short = short
        }

        func symbol(_ stream: inout PNGInflate) throws -> Int {
            // Near the end, read bit by bit so truncation is found at the
            // same bit as for a long code.
            if stream.bitIndex + Self.shortBits <= stream.bitLimit {
                let start = stream.bitIndex
                let entry = Int(short[try stream.bits(Self.shortBits)])
                if entry != 0 {
                    stream.bitIndex = start + (entry & 15)
                    return entry >> 4
                }
                stream.bitIndex = start
            }
            var first = 0, offset = 0, value = 0
            for count in counts.dropFirst() {
                value = (value << 1) | (try stream.bits(1))
                if value >= first && value < first + count { return symbols[offset + value - first] }
                offset += count
                first = (first + count) << 1
            }
            throw BarenError("Unknown PNG Huffman code")
        }
    }

    private static let fixed: Result<(Alphabet, Alphabet), Error> = Result {
        let widths = [Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112)
            + [Int](repeating: 7, count: 24) + [Int](repeating: 8, count: 8)
        return try (Alphabet(widths), Alphabet([Int](repeating: 5, count: 32)))
    }

    private mutating func dynamic() throws -> (Alphabet, Alphabet) {
        let literalCount = try bits(5) + 257
        let distanceCount = try bits(5) + 1
        let lengthCount = try bits(4) + 4
        guard literalCount <= 286 && distanceCount <= 30 else {
            throw BarenError("Invalid PNG Huffman alphabet size")
        }
        var lengths = [Int](repeating: 0, count: 19)
        for index in [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15].prefix(lengthCount) {
            lengths[index] = try bits(3)
        }
        let table = try Alphabet(lengths, complete: true)
        var codes: [Int] = []
        let target = literalCount + distanceCount
        while codes.count < target {
            let symbol = try table.symbol(&self)
            let length: Int, count: Int
            switch symbol {
            case 16:
                guard let last = codes.last else { throw BarenError("Invalid PNG code length repeat") }
                length = last
                count = try bits(2) + 3
            case 17:
                length = 0
                count = try bits(3) + 3
            case 18:
                length = 0
                count = try bits(7) + 11
            default:
                length = symbol
                count = 1
            }
            guard count <= target - codes.count else { throw BarenError("Excess PNG code lengths") }
            codes.append(contentsOf: repeatElement(length, count: count))
        }
        guard codes[256] > 0 else { throw BarenError("Missing PNG end-of-block code") }
        return try (Alphabet(Array(codes.prefix(literalCount))),
                    Alphabet(Array(codes.suffix(distanceCount)), allowEmpty: true))
    }

    private static let lengths = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
                                  35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]

    // Validation needs only the RFC 1950 history window, not the pixels.
    // Both paths check the same stream, exact length and Adler-32.
    private struct Output {
        var storage: [UInt8]
        let mask: Int
        let rowBytes: Int
        private(set) var count = 0
        private var nextFilter = 0
        private var a: UInt32 = 1
        private var b: UInt32 = 0

        init(expected: Int, window: Int, rowBytes: Int) {
            self.rowBytes = rowBytes
            storage = [UInt8](repeating: 0, count: rowBytes == 0 ? expected : min(expected, window))
            mask = rowBytes == 0 ? Int.max : window - 1
        }

        mutating func append(_ value: UInt8) throws {
            if rowBytes > 0, count == nextFilter {
                guard value <= 4 else { throw BarenError("Invalid PNG scanline filter") }
                nextFilter += rowBytes
            }
            storage[count & mask] = value
            count += 1
            a += UInt32(value)
            b += a
            // A 4096-byte batch keeps the larger sum below UInt32.max.
            if count.isMultiple(of: 4096) {
                a %= 65521
                b %= 65521
                try JobDeadline.check()
            }
        }

        mutating func copy(distance: Int, length: Int) throws {
            // Reads may overlap the destination, even across a window wrap.
            for _ in 0..<length { try append(storage[(count - distance) & mask]) }
        }

        var checksum: UInt32 { ((b % 65521) << 16) | (a % 65521) }
    }

    private mutating func block(_ tables: (Alphabet, Alphabet), into output: inout Output, limit: Int) throws {
        while true {
            try checkWork()
            let op = try tables.0.symbol(&self)
            if op == 256 { return }
            guard op < 286, output.count < limit else { throw BarenError("Invalid or oversized PNG block") }
            if op < 256 {
                try output.append(UInt8(op))
                continue
            }
            let index = op - 257
            let extra = index == 28 ? 0 : max(0, index / 4 - 1)
            let length = try Self.lengths[index] + bits(extra)
            let distanceCode = try tables.1.symbol(&self)
            guard distanceCode < 30 else { throw BarenError("Invalid PNG distance code") }
            let distanceBits = max(0, distanceCode / 2 - 1)
            let base = distanceCode < 4 ? distanceCode + 1 : ((2 + (distanceCode & 1)) << distanceBits) + 1
            let distance = try base + bits(distanceBits)
            guard distance <= min(window, output.count), length <= limit - output.count else {
                throw BarenError("Invalid or oversized PNG back-reference")
            }
            try output.copy(distance: distance, length: length)
        }
    }

    mutating func decode(expected: Int) throws -> [UInt8] {
        try inflate(expected: expected, rowBytes: 0)
    }

    mutating func decode(upTo limit: Int) throws -> [UInt8] {
        try inflate(expected: limit, rowBytes: 0, exact: false)
    }

    mutating func validate(expected: Int, rowBytes: Int) throws {
        guard rowBytes > 0, rowBytes <= expected, expected.isMultiple(of: rowBytes) else {
            throw BarenError("Invalid PNG row length")
        }
        _ = try inflate(expected: expected, rowBytes: rowBytes)
    }

    private mutating func inflate(expected: Int, rowBytes: Int, exact: Bool = true) throws -> [UInt8] {
        guard expected > 0 && expected <= ProjectInputs.jobLimit else {
            throw BarenError("PNG scanline limit exceeded")
        }
        try JobDeadline.check()
        var output = Output(expected: expected, window: window, rowBytes: rowBytes)
        var final = false
        while !final {
            try JobDeadline.check()
            final = try bits(1) != 0
            switch try bits(2) {
            case 0:
                bitIndex = (bitIndex + 7) & ~7
                let count = try bits(16), inverted = try bits(16)
                guard count ^ inverted == 65535, count <= expected - output.count,
                      count <= (bitLimit - bitIndex) / 8 else { throw BarenError("Invalid PNG stored block") }
                let start = bitIndex / 8
                for byte in bytes[start..<(start + count)] { try output.append(byte) }
                bitIndex += count * 8
            case 1:
                try block(Self.fixed.get(), into: &output, limit: expected)
            case 2:
                let tables = try dynamic()
                try block(tables, into: &output, limit: expected)
            default: throw BarenError("Reserved PNG compression block")
            }
        }
        guard (!exact || output.count == expected) && (bitIndex + 7) / 8 == bytes.count - 4 else {
            throw BarenError("PNG scanline length mismatch")
        }
        try JobDeadline.check()
        let checksum = bytes.suffix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard output.checksum == checksum else { throw BarenError("Invalid PNG stream checksum") }
        if !exact { output.storage.removeLast(expected - output.count) }
        return output.storage
    }
}
