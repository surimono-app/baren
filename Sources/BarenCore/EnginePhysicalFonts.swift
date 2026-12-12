extension EngineJob {
    func physicalFont(_ name: String) throws -> StockTextFace {
        guard fontProfile == .computerModern, let face = BarenFontFace(rawValue: name), face.hasDeclaredSize else {
            throw fail("Unavailable physical text font: " + name)
        }
        return try StockTextFace.select(face, at: 655360)
    }

    func physicalFontDescription(_ font: FontInstance) throws -> String {
        let metrics = try physicalFont(font.name).metrics
        return font.size == metrics.designSizeSP ? font.name : font.name + " at " + printScaled(font.size)
    }

    func definePhysicalFont(global: Bool) throws {
        let selector = try definitionTarget(nonspace("font selector"))
        assign(selector, .alias(.control("relax")), global: global)
        try scanOptionalEquals()
        var name = try fileArgument()
        if name.hasSuffix(".tfm") { name.removeLast(4) }
        try definePhysicalFont(name, selector: selector, global: global)
    }

    func definePhysicalFont(_ name: String, selector: TeXSymbol, global: Bool) throws {
        var size = try physicalFont(name).metrics.designSizeSP
        if try glueKeyword("at") { size = try readDimension() }
        else if try glueKeyword("scaled") {
            let factor = try integer()
            guard (1...32768).contains(factor) else { throw fail("Invalid physical font scale") }
            size = size * Int64(factor) / 1000
        }
        guard (1..<(1 << 27)).contains(size) else { throw fail("Invalid physical font size") }
        let font = FontInstance(name: name, size: size)
        knownNFSSPhysicalFonts.insert(font)
        try checkPhysicalFontPolicyDuringSubstitution(font)
        assign(selector, .textFont(font), global: global)
        try finishAssignment()
    }

    func selectPhysicalFont(_ font: FontInstance, global: Bool) throws {
        guard let face = BarenFontFace(rawValue: font.name) else { throw fail("Unknown physical text font") }
        // TeX selects a physical instance without changing NFSS's requested
        // family, size or baseline. A later selectfont reinstates that request.
        func select(in value: inout TeXState) {
            value.font.isNull = false
            value.font.face = face
            value.font.explicitFields = true
            value.font.pending = true
            value.font.selections += 1
            value.dimensions["fontsize"] = font.size
        }
        select(in: &state)
        knownNFSSPhysicalFonts.insert(font)
        try checkPhysicalFontPolicyDuringSubstitution(font)
        if global { for i in saved.indices { select(in: &saved[i]) } }
        emit(.fontFace(face))
        emit(.fontSelection(sizeSP: font.size, baselineSP: state.dimensions["baselineskip", default: 0]))
    }
}
