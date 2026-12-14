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

    // Two concentric ellipses with opposite winding leave the center clear.
    // The renderer uses its ordinary SVG path mode for unmapped symbols.
    static let display: String = {
        let slots = String(repeating: "{},", count: Int(slot)) + "{}"
        let empty = String(repeating: "null,", count: Int(slot))
        let path = "M845 257 A414 413 0 1 0 17 257 A414 413 0 1 0 845 257 Z " +
                   "M799 257 A368 367 0 1 1 63 257 A368 367 0 1 1 799 257 Z"
        return #"{"id":"BarenRing","fonts":[],"slots":[\#(slots)],"paths":[\#(empty)"\#(path)"],"glyphNames":[\#(empty)"circlecopyrt"]}"#
    }()
}

extension EngineJob {
    // The OMS accent stacks two rows at one baseline. In a top-aligned
    // vertical box the first row supplies the height and the last the depth.
    // A taller circle can therefore extend above the reported height.
    func packCircledText(at source: SourcePoint) throws {
        guard fontProfile == .computerModern, !state.font.isNull, state.font.face == TXTextRing.face,
              try textValue([controlToken("cf@encoding")]) == "OMS" else {
            throw fail("Circled text requires the OMS TX symbol face", at: source)
        }
        guard state.globalDefinitions == 0, afterAssignmentToken == nil,
              state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              state.tokenLists[Self.everyVBoxRegister]?.isEmpty ?? true,
              ["ooalign", "oalign"].allSatisfy({ getMeaning(controlToken($0)) == nil }),
              try hasKernelMeaning(controlToken("ialign"), named: "ialign"),
              ["hbox", "raise", "char", "vtop", "halign", "crcr", "hfil"].allSatisfy({
                  isOriginalPrimitive(controlToken($0))
              }) else {
            throw fail("Changed alignment or box setup in circled text is unsupported", at: source)
        }
        let text = try argument()
        let open = TeXToken(symbol: .character("{", 1), point: source)
        let close = TeXToken(symbol: .character("}", 2), point: source)
        let raise = [open, controlToken("raise")] + symbolList(".07ex", source)
        let contents = [controlToken("hbox"), open, controlToken("upshape")] + text + [close, close]
        var label = try scanArgument(raise + contents) { try captureHorizontalBox(at: source) }
        // The alignment's second row is not an explicit hbox in TeX.
        // A callback installed while setting the argument cannot be replayed.
        guard state.tokenLists[Self.everyHBoxRegister]?.isEmpty ?? true,
              afterAssignmentToken == nil, isOriginalPrimitive(controlToken("char")) else {
            throw fail("Changed circle row setup during text accent", at: source)
        }
        let slot = [open, controlToken("char")] + symbolList("13", source) + [close]
        let ring = try scanArgument(slot) { try captureHorizontalBox(at: source) }
        // The label row has \hfil on both sides. The ring has none, so
        // the wider of the two rows sets the advance and the ring stays left.
        label.horizontalShift = max(0, ring.width - label.width + 1) / 2
        let box = try packVerticalNodes([.box(label), .kern(-label.depth - ring.height), .box(ring)],
            to: .natural, maxDepth: state.dimensions["boxmaxdepth", default: 1_073_741_823], at: source, topAligned: true)
        try appendStoredBox(box, at: source)
    }

    func writeTXTextSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, state.font.face == TXTextRing.face else { return false }
        guard code == Int(TXTextRing.slot) else {
            throw fail("Unavailable TX symbol slot: " + String(code), at: point)
        }
        try writeEncodedSymbol(EncodedTextSymbol(slot: TXTextRing.slot, text: "◯", encoding: .oms), at: point)
        return true
    }
}
