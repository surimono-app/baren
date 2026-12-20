// Finite PNG profile for the pdfTeX driver. Validate the entire container
// and scanline stream with bounded memory before it can enter a document.
// Specification: https://www.w3.org/TR/png-3/
struct RGBPNG {
    /// Preserve the file's density separately from the current pdfTeX
    /// register. A new image object can refer to previously validated bytes.
    struct Metrics {
        let width, height: Int
        let hasAlpha: Bool
        let dpiX, dpiY: Int64

        func dimensions(fallbackDPI: Int64) throws -> (width: Int64, height: Int64) {
            func size(_ pixels: Int, _ dpi: Int64) throws -> Int64 {
                let value = (Int64(pixels) * 7227 * 65536 + dpi * 50) / (dpi * 100)
                guard value > 0 && value <= 1_073_741_823 else {
                    throw BarenError("PNG natural dimension exceeds TeX range")
                }
                return value
            }
            let fallback = fallbackDPI <= 0 ? 72 : min(65535, fallbackDPI)
            return try (size(width, dpiX == 0 ? fallback : dpiX),
                        size(height, dpiY == 0 ? fallback : dpiY))
        }
    }

    let metrics: Metrics
    let scanlineBytes: Int
    let pixels: [UInt8]

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var crc = UInt32(index)
        for _ in 0..<8 { crc = (crc >> 1) ^ ((crc & 1) == 1 ? 0xedb88320 : 0) }
        return crc
    }

    private static func checksum(_ bytes: ArraySlice<UInt8>) throws -> UInt32 {
        var value = UInt32.max
        for i in bytes.indices {
            if i.isMultiple(of: 16384) { try JobDeadline.check() }
            value = (value >> 8) ^ crcTable[Int((value ^ UInt32(bytes[i])) & 255)]
        }
        return value ^ UInt32.max
    }

    private struct Payload {
        let metrics: Metrics
        let channels: Int
        let compressed: [UInt8]
        let profile: Range<Int>?
        var rowBytes: Int { channels * metrics.width + 1 }
        var scanlineBytes: Int { rowBytes * metrics.height }
    }

    // PNG 3 §§11.3.3.2 and 11.3.5.1. Inspect bytes directly: neither the
    // Latin-1 keywords nor the UTC date depend on the host locale.
    private static func validText(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let separator = bytes.prefix(80).firstIndex(of: 0), separator > bytes.startIndex,
              !bytes[(separator + 1)...].contains(0) else { return false }
        return validKeyword(bytes[..<separator])
    }

    private static func validKeyword(_ bytes: ArraySlice<UInt8>) -> Bool {
        var space = true
        for byte in bytes {
            guard (32...126).contains(byte) || byte >= 161 else { return false }
            if byte == 32 && space { return false }
            space = byte == 32
        }
        return !space
    }

    private static func validTime(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.count == 7 else { return false }
        let i = bytes.startIndex
        let year = Int(bytes[i]) * 256 + Int(bytes[i + 1])
        let month = Int(bytes[i + 2])
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return (1...12).contains(month) && (1...days[month - 1]).contains(Int(bytes[i + 3])) &&
            bytes[i + 4] < 24 && bytes[i + 5] < 60 && bytes[i + 6] <= 60
    }

    private static func payload(_ data: [UInt8], remaining: Int) throws -> Payload {
        guard data.count <= ProjectInputs.fileLimit,
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else {
            throw BarenError("Expected a PNG image within the file limit")
        }
        func word(_ i: Int) -> UInt32 {
            data[i..<(i + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        var width = 0, height = 0, x: Int64 = 0, y: Int64 = 0
        var channels = 0
        var offset = 8, sawPhysical = false, sawSRGB = false, sawData = false, sawEnd = false
        var sawGamma = false, sawTime = false, endedData = false
        var sawBackground = false, sawExif = false
        var profile: Range<Int>?
        var compressed: [UInt8] = []
        let budget = min(remaining, ProjectInputs.jobLimit)
        while offset < data.count {
            try JobDeadline.check()
            guard data.count - offset >= 12, let size = Int(exactly: word(offset)),
                  size <= data.count - offset - 12 else { throw BarenError("Invalid PNG chunk length") }
            let kind = word(offset + 4)
            let start = offset + 8, end = start + size
            guard try Self.checksum(data[(offset + 4)..<end]) == word(end) else {
                throw BarenError("Invalid PNG chunk checksum")
            }
            guard width > 0 || kind == 0x49484452 else { throw BarenError("Missing initial PNG header") }
            if sawData && kind != 0x49444154 { endedData = true }
            switch kind {
            case 0x49484452: // IHDR
                guard offset == 8, size == 13, data[start + 8] == 8,
                      data[start + 9] == 2 || data[start + 9] == 6,
                      data[(start + 10)..<end].elementsEqual([0, 0, 0]) else {
                    throw BarenError("Expected one non-interlaced 8-bit RGB or RGBA PNG header")
                }
                channels = data[start + 9] == 6 ? 4 : 3
                guard let w = Int(exactly: word(start)), let h = Int(exactly: word(start + 4)),
                      w > 0, h > 0, budget > channels, w <= (budget - 1) / channels,
                      h <= budget / (1 + channels * w) else {
                    throw BarenError("Invalid or oversized PNG dimensions")
                }
                width = w
                height = h
            case 0x73524742: // sRGB
                // The complete source, including rendering intent, reaches
                // the image decoder unchanged. This chunk must precede IDAT.
                guard !sawSRGB, profile == nil, !sawData, size == 1, data[start] <= 3 else {
                    throw BarenError("Invalid PNG sRGB rendering intent")
                }
                sawSRGB = true
            case 0x69434350: // iCCP
                guard profile == nil, !sawSRGB, !sawData,
                      let nul = data[start..<end].prefix(80).firstIndex(of: 0), nul > start,
                      validKeyword(data[start..<nul]), end - nul > 2, data[nul + 1] == 0 else {
                    throw BarenError("Invalid PNG ICC profile")
                }
                var stream = try PNGInflate(Array(data[(nul + 2)..<end]))
                let bytes = try stream.decode(upTo: 16_384)
                guard RGBDisplayProfile.accepts(bytes) else { throw BarenError("Unsupported PNG ICC profile") }
                profile = offset..<(end + 4)
            case 0x67414d41: // gAMA
                // PNG 3 table 17 specifies this exact fallback for sRGB.
                // A standalone gamma needs its own color interpretation.
                guard !sawGamma, !sawData, size == 4, word(start) == 45_455 else {
                    throw BarenError("Unsupported PNG gamma")
                }
                sawGamma = true
            case 0x74494d45: // tIME
                guard !sawTime, validTime(data[start..<end]) else {
                    throw BarenError("Invalid PNG modification time")
                }
                sawTime = true
            case 0x74455874: // tEXt
                guard validText(data[start..<end]) else { throw BarenError("Invalid PNG text") }
            case 0x624b4744: // bKGD
                // RGB8 samples are stored in three 16-bit fields. A suggested
                // background does not composite or replace any image samples.
                guard !sawBackground, !sawData, size == 6,
                      data[start] == 0, data[start + 2] == 0, data[start + 4] == 0 else {
                    throw BarenError("Invalid PNG background color")
                }
                sawBackground = true
            case 0x65584966: // eXIf
                guard !sawExif, Self.dimensionExif(data[start..<end], width: width, height: height) else {
                    throw BarenError("Unsupported PNG Exif metadata")
                }
                sawExif = true
            case 0x70485973: // pHYs
                guard !sawPhysical, !sawData, size == 9, data[end - 1] <= 1 else {
                    throw BarenError("Invalid PNG physical dimensions")
                }
                sawPhysical = true
                let horizontal = Int64(word(start)), vertical = Int64(word(start + 4))
                if data[end - 1] == 1 {
                    let dx = (horizontal * 254 + 5000) / 10000
                    let dy = (vertical * 254 + 5000) / 10000
                    // The pinned pdfTeX uses the fallback for both axes
                    // when either density rounds to zero or exceeds 65535.
                    if (1...65535).contains(dx), (1...65535).contains(dy) {
                        x = dx
                        y = dy
                    }
                }
            case 0x49444154: // IDAT
                guard !endedData else { throw BarenError("Nonconsecutive PNG data chunks") }
                guard !sawGamma || sawSRGB else { throw BarenError("Unsupported PNG gamma without sRGB") }
                sawData = true
                compressed.append(contentsOf: data[start..<end])
            case 0x49454e44: // IEND
                guard sawData, size == 0, end + 4 == data.count else {
                    throw BarenError("Invalid PNG end chunk")
                }
                sawEnd = true
            default:
                // Even ancillary chunks can alter color or transparency.
                throw BarenError("Unsupported PNG chunk")
            }
            offset = end + 4
        }
        guard sawEnd else { throw BarenError("Missing PNG end chunk") }
        let metrics = Metrics(width: width, height: height, hasAlpha: channels == 4, dpiX: x, dpiY: y)
        return Payload(metrics: metrics, channels: channels, compressed: compressed, profile: profile)
    }

    // Accept only one IFD pointing to an Exif IFD with two matching LONG
    // dimensions. In particular no orientation, thumbnail or color override
    // can affect the decoder. All offsets are relative to the TIFF header.
    private static func dimensionExif(_ data: ArraySlice<UInt8>, width: Int, height: Int) -> Bool {
        guard data.count == 56 else { return false }
        let base = data.startIndex
        let little = data[base] == 0x49
        guard (little || data[base] == 0x4d), data[base] == data[base + 1] else { return false }
        func word(_ offset: Int, bytes: Int = 4) -> UInt32 {
            var result: UInt32 = 0
            for i in 0..<bytes {
                result = (result << 8) | UInt32(data[base + offset + (little ? bytes - 1 - i : i)])
            }
            return result
        }
        func entry(_ offset: Int, _ tag: UInt32, _ value: UInt32) -> Bool {
            word(offset, bytes: 2) == tag && word(offset + 2, bytes: 2) == 4 &&
                word(offset + 4) == 1 && word(offset + 8) == value
        }
        return word(2, bytes: 2) == 42 && word(4) == 8 && word(8, bytes: 2) == 1 &&
            entry(10, 0x8769, 26) && word(22) == 0 && word(26, bytes: 2) == 2 &&
            entry(28, 0xa002, UInt32(width)) && entry(40, 0xa003, UInt32(height)) && word(52) == 0
    }

    // All samples in the supported RGB8/RGBA8 profile are legal. Once
    // each filter byte and the entire compressed stream have been checked,
    // unfiltering cannot affect acceptance. Keep the original IDAT stream.
    static func validate(_ data: [UInt8], remaining: Int) throws
        -> (metrics: Metrics, scanlineBytes: Int, profile: Range<Int>?) {
        let input = try payload(data, remaining: remaining)
        var stream = try PNGInflate(input.compressed)
        try stream.validate(expected: input.scanlineBytes, rowBytes: input.rowBytes)
        return (input.metrics, input.scanlineBytes, input.profile)
    }

    init(_ data: [UInt8], remaining: Int = ProjectInputs.jobLimit) throws {
        let input = try Self.payload(data, remaining: remaining)
        metrics = input.metrics
        scanlineBytes = input.scanlineBytes
        var stream = try PNGInflate(input.compressed)
        var filtered = try stream.decode(expected: scanlineBytes)
        try Self.reconstruct(&filtered, stride: input.rowBytes - 1, rows: metrics.height, channels: input.channels)
        pixels = filtered
    }

    // Decode in place. The three predictor bytes always come from the
    // reconstructed prefix, before the next unread scanline or sample.
    private static func reconstruct(_ bytes: inout [UInt8], stride: Int, rows: Int, channels: Int) throws {
        var source = 0, target = 0
        for row in 0..<rows {
            let filter = bytes[source]
            source += 1
            guard filter <= 4 else { throw BarenError("Invalid PNG scanline filter") }
            for column in 0..<stride {
                if target.isMultiple(of: 16384) { try JobDeadline.check() }
                let a = column >= channels ? bytes[target - channels] : 0
                let b = row > 0 ? bytes[target - stride] : 0
                let c = column >= channels && row > 0 ? bytes[target - stride - channels] : 0
                let predictor: UInt8
                switch filter {
                case 1: predictor = a
                case 2: predictor = b
                case 3: predictor = UInt8((Int(a) + Int(b)) / 2)
                case 4:
                    let pa = abs(Int(b) - Int(c)), pb = abs(Int(a) - Int(c))
                    let pc = abs(Int(a) + Int(b) - 2 * Int(c))
                    predictor = pa <= pb && pa <= pc ? a : pb <= pc ? b : c
                default: predictor = 0
                }
                bytes[target] = bytes[source] &+ predictor
                target += 1
                source += 1
            }
        }
        bytes.removeLast(rows)
    }
}
