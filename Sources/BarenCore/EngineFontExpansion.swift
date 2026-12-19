// Expansion weights belong to the loaded font, including its size.
// Registering a weight alone never enables expansion of that font.
struct ExpansionCharacter: Hashable, Sendable {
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
        guard expansionCodes[key, default: 1000] != value else { return }
        if !isRunningFieldPickup(key.font) { try checkExpansionContext() }
        // Like a fontdimen, this value survives the current group.
        if value == 1000 {
            expansionCodes.removeValue(forKey: key)
        } else {
            guard expansionCodes[key] != nil || expansionCodes.count < 65_536 else {
                throw fail("Font expansion code limit exceeded")
            }
            expansionCodes[key] = value
        }
        runningPagePacking?.fontUpdates.codes[key] = value
        emit(.fontExpansionCode(key.font.name, key.font.size, key.slot, value))
    }
}

struct FontExpansion: Equatable, Sendable {
    let stretch: Int
    let shrink: Int
    let step: Int
}

extension EngineJob {
    // Native output can discard the events produced by its private
    // measurement. A font property would survive even at level zero.
    func checkExpansionContext() throws {
        guard !isPackingRunningHead, !isPackingRunningPageMaterial, !isPackingStandardOutputLayer,
              !isRunningNativeCustomOutput, !isMeasuringNativeColumn, io.shippingPage == nil else {
            throw fail("Font expansion in running page material is unsupported")
        }
    }

    // This is a pdfTeX extension command, not an assignment. In particular
    // it must leave a pending \afterassignment token alone.
    func declareFontExpansion() throws {
        guard supportsFontCharacterWidth else { throw fail("Font expansion requires a pdfTeX font profile") }
        let font = try physicalFontOperand("Font expansion", depth: nil)
        guard font.name != "nullfont" else { throw fail("Invalid font identifier for expansion") }
        let key = FontInstance(name: font.name, size: font.size)
        try scanOptionalEquals()
        let stretch = min(1000, max(0, try integer()))
        let shrink = min(500, max(0, try integer()))
        let step = min(100, max(0, try integer()))
        guard step > 0 else { throw fail("Invalid font expansion step") }
        let spec = FontExpansion(stretch: stretch - stretch % step, shrink: shrink - shrink % step, step: step)
        guard spec.stretch + spec.shrink > 0 else { throw fail("Invalid font expansion limits") }
        guard try glueKeyword("autoexpand") else { throw fail("Pre-expanded font instances are unsupported") }
        if let token = try nextExpanded(), token.symbol.category != 10 { try putBackExpanded([token]) }
        if let prior = expansionFonts[key] {
            guard prior == spec else { throw fail("Conflicting expansion settings for the same font") }
            return
        }
        if !isRunningFieldPickup(key) { try checkExpansionContext() }
        if StockT1Metric.supportsExpansion(key.name) {
            try checkStockT1Metric(key, at: point, expansion: true)
        }
        guard expansionFonts.count < 4096 else { throw fail("Too many expanded fonts") }
        expansionFonts[key] = spec
        runningPagePacking?.fontUpdates.expansion[key] = spec
        emit(.fontExpansion(key.name, key.size, stretch: spec.stretch, shrink: spec.shrink, step: spec.step))
    }
}
