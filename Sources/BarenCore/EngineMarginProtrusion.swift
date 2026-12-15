import BarenParagraph

struct FontProtrusionCode: Hashable, Sendable {
    let name: String
    let size: Int64
    let slot: UInt8
    let right: Bool

    static let primitives: Set<String> = ["lpcode", "rpcode"]
    private static let romanNames: Set<String> = ["cmr5", "cmr6", "cmr7", "cmr8", "cmr9", "cmr10", "cmr12", "cmr17",
                                                   "cmbx5", "cmbx6", "cmbx7", "cmbx8", "cmbx9", "cmbx10", "cmbx12"]

    static func supports(_ name: String) -> Bool { romanNames.contains(name) }

    static func amount(quad: Int64, code: Int64) -> Int64 {
        let product = quad * code
        return product / 1000 + (product % 1000 >= 500 ? 1 : 0)
    }
}

extension EngineJob {
    func protrusionCodeOperand(_ name: String, depth: Int?) throws -> FontProtrusionCode {
        guard supportsFontCharacterWidth else {
            throw fail("Margin protrusion codes require a supported pdfTeX font profile")
        }
        let token = try expandedOperand("font for margin protrusion code", deferBranchAt: depth)
        let font: FontInstance
        if case .textFont(let selected)? = getMeaning(token) { font = selected }
        else if primitiveName(token) == "font" {
            let chosen = try selectedTextFont()
            font = FontInstance(name: chosen.name, size: chosen.size)
        } else if primitiveName(token) == "nullfont" {
            font = FontInstance(name: "nullfont", size: 0)
        } else {
            throw fail("Unsupported font selector for margin protrusion code", at: token.point)
        }
        guard (0..<(1 << 27)).contains(font.size),
              font.name == "nullfont" || FontProtrusionCode.supports(font.name) else {
            throw fail("Only OT1 upright Computer Modern roman font protrusion codes are supported", at: token.point)
        }
        let slot = UInt8(try eightBitCharacterCode(deferBranchAt: depth))
        return FontProtrusionCode(name: font.name, size: font.size, slot: slot, right: name == "rpcode")
    }

    func assignProtrusionCode(_ name: String) throws {
        guard !isPackingRunningHead, !isPackingRunningPageMaterial, !isPackingStandardOutputLayer,
              !isRunningNativeCustomOutput, !isMeasuringNativeColumn, io.shippingPage == nil else {
            throw fail("Changing margin protrusion codes in running page material is unsupported")
        }
        let key = try protrusionCodeOperand(name, depth: nil)
        try scanOptionalEquals()
        let code = Int64(min(1000, max(-1000, try integer())))
        if code != 0, fontProtrusionCodes[key] == nil, fontProtrusionCodes.count >= 16_384 {
            throw fail("Margin protrusion code limit exceeded")
        }
        if code == 0 { fontProtrusionCodes.removeValue(forKey: key) }
        else { fontProtrusionCodes[key] = code }
        // Like fontdimen, this belongs to the font, not the save stack.
        emit(.fontProtrusionCode(key.name, key.size, key.slot, key.right, code))
    }
}
