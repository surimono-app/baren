// One OMS text glyph. No TX font program, outline or TFM is distributed.
// At 16pt TeX's dimensions in sp expose the 12.20 values directly.
// See Notices/TX-text-ring.md for the probe and drawing construction.
enum TXTextRing {
    static let font = "txsy"
    static let face = BarenFontFace.computerModern(font)
    static let slot: UInt8 = 13

    // Encode a single character in the same format as the stock metrics.
    // This retains TeX's staged scaling, including at non-design sizes.
    static let metrics: [UInt8] = {
        let directory: [UInt16] = [23, 2, 13, 13, 2, 2, 2, 1, 0, 0, 0, 7]
        let words: [UInt32] = [
            0o202620253, 10 << 20,                  // DVI checksum and design size
            0x0111_0000,                            // character 13 uses index 1 for w, h, d
            0, 903873, 0, 696778, 0, 162529, 0,     // width, height, depth, italic tables
            18153 << 4, 0, 0, 0, 462422, 1048576, 0 // seven text parameters
        ]
        return directory.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
            + words.flatMap { withUnsafeBytes(of: $0.bigEndian) { Array($0) } }
    }()
}

extension EngineJob {
    func writeTXTextSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, state.font.face == TXTextRing.face else { return false }
        guard code == Int(TXTextRing.slot) else {
            throw fail("Unavailable TX symbol slot: " + String(code), at: point)
        }
        try writeEncodedSymbol(EncodedTextSymbol(slot: TXTextRing.slot, text: "◯", encoding: .oms), at: point)
        return true
    }
}
