extension EngineJob {
    // A physical selector names a TFM, not an NFSS family or a face alias.
    // Keep the two profiles disjoint, including for explicit font definitions.
    func physicalFont(_ name: String) throws -> (face: BarenFontFace, metrics: TeXFontMetrics) {
        if fontProfile == .bundled {
            let face: BarenFontFace
            switch name {
            case "barenroman": face = .regular
            case "barenbold": face = .bold
            case "barenslanted": face = .slanted
            default: throw fail("Unavailable physical text font: " + name)
            }
            return try (face, Self.metrics(for: face, regular: Self.fixedFontMetrics.get()))
        }
        guard let face = BarenFontFace(rawValue: name), face.hasDeclaredSize else {
            throw fail("Unavailable physical text font: " + name)
        }
        return try (face, StockTextFace.select(face, at: 655360).metrics)
    }

    func physicalFontDescription(_ font: FontInstance) throws -> String {
        // Inspecting a family register does not select its math TFM for text.
        let metrics: TeXFontMetrics
        if fontProfile == .computerModern, let math = try MathFont.catalog.get()[font.name] {
            metrics = math
        } else {
            metrics = try physicalFont(font.name).metrics
        }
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
        let identifier: String
        switch selector {
        case .control(let control): identifier = control.isEmpty ? "FONT" : control
        case .active(let scalar): identifier = "FONT" + String(scalar)
        default: throw fail("Expected a font selector")
        }
        try registerFontIdentifier(font, named: identifier, explicit: true)
        assign(selector, .textFont(font), global: global)
        if global, let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup,
           selector == .control(acquisition.request.key) {
            // Record provenance at the definition, not after package hooks
            // have had a chance to reassign or shadow the selector.
            try rememberExecutedBodyFontCache(acquisition.request.key, font: font)
        }
        try finishAssignment()
    }

    func selectPhysicalFont(_ font: FontInstance, global: Bool) throws {
        let face = try physicalFont(font.name).face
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
