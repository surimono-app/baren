// Selected NewTX math encodings. Keep a raw \char distinct from OT1 and
// ordinary symbol commands. Slot 185 in LMS, for example, supplies the
// parenthesis that amsmath measures when resetting its math strut.
extension NewTXFonts {
    static let symbolFonts: Set<String> = ["ntxsy", "ntxsy5", "ntxsy7"]
    private static let symbols: [UInt8: String] = [
        0: "−", 1: "·", 2: "×", 3: "∗", 4: "÷", 6: "±", 7: "∓", 8: "⊕", 15: "•",
        17: "≡", 20: "≤", 21: "≥", 24: "∼", 32: "←", 33: "→", 34: "↑", 35: "↓",
        36: "↔", 40: "⇐", 41: "⇒", 49: "∞", 50: "∈", 56: "∀", 57: "∃", 58: "¬",
        59: "∅", 102: "{", 103: "}", 104: "⟨", 105: "⟩", 106: "|", 107: "‖",
        110: "∖", 112: "√", 114: "∇", 121: "†", 122: "‡", 123: "¶", 152: "∏", 153: "∑",
        157: "/", 185: "(", 186: ")", 187: "[", 188: "]", 207: "+", 208: "·", 209: "·",
        210: "◦", 211: "•", 212: "•", 213: "•", 215: "{", 216: "}"
    ]
    private static let lettersA: [UInt8: String] = [
        58: "≔", 59: "≕", 60: "≠", 61: "=", 62: "{", 63: "}", 64: "∂"
    ]

    static func character(in name: String, slot: UInt8) -> String? {
        if symbolFonts.contains(name) { return symbols[slot] }
        return name == "ntxmia" ? lettersA[slot] : nil
    }
}

extension EngineJob {
    func writeNewTXMathSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, case .computerModern(let name) = state.font.face,
              NewTXFonts.math.contains(name) else { return false }
        guard let slot = UInt8(exactly: code), let text = NewTXFonts.character(in: name, slot: slot) else {
            throw fail("Unavailable NewTX math character: " + name + "/" + String(code), at: point)
        }
        let encoding: StockTextEncoding = name == "ntxmia" ? .newTXLettersA : .lms
        try writeEncodedSymbol(EncodedTextSymbol(slot: slot, text: text, encoding: encoding), at: point)
        return true
    }
}
