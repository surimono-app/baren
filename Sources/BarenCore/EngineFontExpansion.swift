// Expansion weights belong to the loaded font, including its size.
// Registering a weight alone never enables expansion of that font.
struct ExpansionCharacter: Hashable {
    let font: FontInstance
    let slot: UInt8
}

extension EngineJob {
    func expansionCharacter(depth: Int?) throws -> ExpansionCharacter {
        guard supportsFontCharacterWidth else {
            throw fail("Expansion codes require stock fonts and a pdfTeX-compatible engine")
        }
        let font = try physicalFontOperand("Expansion code", depth: depth)
        let slot = UInt8(try eightBitCharacterCode(deferBranchAt: depth))
        return ExpansionCharacter(font: FontInstance(name: font.name, size: font.size), slot: slot)
    }

    func assignExpansionCode() throws {
        let key = try expansionCharacter(depth: nil)
        try scanOptionalEquals()
        let value = min(1000, max(0, try integer()))
        // Like a fontdimen, this value survives the current group.
        if value == 1000 {
            expansionCodes.removeValue(forKey: key)
        } else {
            guard expansionCodes[key] != nil || expansionCodes.count < 65_536 else {
                throw fail("Font expansion code limit exceeded")
            }
            expansionCodes[key] = value
        }
    }
}
