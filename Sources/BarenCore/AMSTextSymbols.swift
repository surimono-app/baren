// amsart selects the AMSa font in text mode for its proof-ending square.
// Keep that physical slot distinct from both Unicode input and OT1 letters.
extension StockTextFace {
    static let amsTextNames: Set<String> = ["msam5", "msam7", "msam10"]
}

extension EngineJob {
    func writeAMSTextSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, case .computerModern(let name) = state.font.face,
              StockTextFace.amsTextNames.contains(name) else { return false }
        guard code == 3 else {
            throw fail("Rendering this AMSa text slot is unavailable: " + String(code), at: point)
        }
        try writeEncodedSymbol(EncodedTextSymbol(slot: 3, text: "□", encoding: .amsa), at: point)
        return true
    }
}
