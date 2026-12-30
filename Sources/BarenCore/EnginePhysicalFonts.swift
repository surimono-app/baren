extension EngineJob {
    // A physical selector names a TFM, not an NFSS family or a face alias.
    // Keep the two profiles disjoint, including for explicit font definitions.
    func physicalFont(_ name: String) throws -> (face: TextFace, metrics: TeXFontMetrics) {
        if fontProfile == .bundled {
            let face: TextFace
            switch name {
            case "barenroman": face = .regular
            case "barenbold": face = .bold
            case "barenslanted": face = .slanted
            default:
                var diagnostic = fail("Unavailable physical text font: " + name)
                if let face = TextFace(rawValue: name), face.hasDeclaredSize,
                   (try? StockTextFace.select(face, at: 655360)) != nil {
                    diagnostic.requirement = .stockTextFont
                }
                throw diagnostic
            }
            return try (face, Self.metrics(for: face, regular: Self.fixedFontMetrics.get()))
        }
        if let loaded = nfssFonts.externalMetrics[name], let face = loaded.face {
            return (.dvips(face), loaded.metrics)
        }
        guard let face = TextFace(rawValue: name), face.hasDeclaredSize else {
            throw fail("Unavailable physical text font: " + name)
        }
        return try (face, StockTextFace.select(face, at: 655360).metrics)
    }

    func physicalMetrics(_ name: String) throws -> TeXFontMetrics {
        if let metrics = nfssFonts.externalMetrics[name]?.metrics { return metrics }
        return try physicalFont(name).metrics
    }

    func definitionMetrics(_ name: String) throws -> TeXFontMetrics {
        let path = name + ".tfm"
        guard fontProfile == .computerModern, engineProfile.usesPDFTeXPrimitives,
              NFSSFontInventory.metricPaths[path] != nil, nfssFonts.externalMetrics[name] == nil,
              let input = try virtualSource(path) else { return try physicalMetrics(name) }
        try chargeInput(input.file.byteCount, for: .data)
        let metrics: TeXFontMetrics
        do { metrics = try TeXFontMetrics(data: input.file.originalBytes) }
        catch { throw fail("Invalid physical font metric: " + path) }
        let face = DvipsTextFace(name: name, data: input.file.originalBytes, metrics: metrics)
        nfssFonts.externalMetrics[name] = (metrics, input, face)
        return metrics
    }

    // Inspecting a family register does not select its math TFM for text.
    func inspectedMetrics(_ font: FontInstance) throws -> TeXFontMetrics {
        if fontProfile == .computerModern, let math = try MathFont.catalog.get()[font.name] { return math }
        return try physicalMetrics(font.name)
    }

    func physicalFontDescription(_ font: FontInstance) throws -> String {
        let metrics = try inspectedMetrics(font)
        return font.size == metrics.designSizeSP ? font.name : font.name + " at " + printScaled(font.size)
    }

    var supportsFontCharacterWidth: Bool {
        engineProfile.usesPDFTeXPrimitives && fontProfile == .computerModern
    }

    func physicalFontOperand(_ purpose: String, depth: Int?) throws -> TextFont {
        let token = try expandedOperand("font identifier", deferBranchAt: depth)
        let font: TextFont
        if case .textFont(let selected)? = getMeaning(token) {
            font = (selected.name, try inspectedMetrics(selected), selected.size)
        } else if let name = primitiveName(token), ["textfont", "scriptfont", "scriptscriptfont"].contains(name) {
            let family = try selectedMathFamily(name, depth: depth)
            font = family.map { ($0.name, $0.metrics, $0.size) } ?? ("nullfont", .null, 0)
        } else if primitiveName(token) == "font" {
            font = try selectedTextFont()
        } else if primitiveName(token) == "nullfont" {
            font = ("nullfont", .null, 0)
        } else {
            throw fail(purpose + " requires a font identifier", at: token.point)
        }
        return font
    }

    enum FontCharacterDimension: String {
        case width = "wd", height = "ht", depth = "dp", italic = "ic"
    }

    // e-TeX reads the font before the character code, even for nullfont.
    // Read the signed TFM dimension directly: box packing can clamp depths
    // and a character whose width is zero can still have other dimensions.
    func fontCharacterDimension(_ kind: FontCharacterDimension, deferBranchAt depth: Int?) throws -> Int64 {
        let purpose = "Fontchar" + kind.rawValue
        guard supportsFontCharacterWidth else {
            throw fail(purpose + " requires stock fonts and a pdfTeX-compatible engine")
        }
        let font = try physicalFontOperand(purpose, depth: depth)
        let slot = UInt8(try eightBitCharacterCode(deferBranchAt: depth))
        // The TX ring table contains only slot 13, but the source TFM has
        // slots 0...127. Never report an unmeasured character as absent.
        if font.name == TXTextRing.font, slot < 128, slot != TXTextRing.slot {
            let quantity = kind == .width ? "width" : "metric"
            throw fail("Unavailable TX symbol " + quantity + ": " + String(slot))
        }
        guard (0..<(1 << 27)).contains(font.size) else {
            throw fail("Invalid font size for fontchar" + kind.rawValue)
        }
        guard let record = font.metrics.indexedDimensions(of: slot) else { return 0 }
        let word: UInt32
        switch kind {
        case .width: word = record.width
        case .height: word = record.height
        case .depth: word = record.depth
        case .italic: word = record.italic
        }
        guard let scaled = TeXFontMetrics.scaleFixWord(word, sizeSP: font.size) else {
            throw fail("Invalid font metric for fontchar" + kind.rawValue)
        }
        return scaled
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
        var size = try definitionMetrics(name).designSizeSP
        if try glueKeyword("at") { size = try readDimension() }
        else if try glueKeyword("scaled") {
            let factor = try integer()
            guard (1...32768).contains(factor) else { throw fail("Invalid physical font scale") }
            size = size * Int64(factor) / 1000
        }
        guard (1..<(1 << 27)).contains(size) else { throw fail("Invalid physical font size") }
        let font = FontInstance(name: name, size: size)
        if global, isPackingRunningPageMaterial { try checkRunningFontDefinition(font, selector: selector) }
        if global, let acquisition = nfssBodyAcquisition, selector == .control(acquisition.request.key),
           !nfssFonts.physical.contains(font), isDeclaredTypewriter(font) {
            nfssBodyAcquisition?.freshTypewriterFont = font
        }
        nfssFonts.record(font)
        try checkPhysicalFontPolicyDuringSubstitution(font)
        let identifier: String
        switch selector {
        case .control(let control): identifier = control.isEmpty ? "FONT" : control
        case .xeControl(let key): identifier = key.spelling
        case .active(let scalar): identifier = "FONT" + String(scalar)
        default: throw fail("Expected a font selector")
        }
        try registerFontIdentifier(font, named: identifier, explicit: true)
        assign(selector, .textFont(font), global: global)
        if global, let acquisition = nfssBodyAcquisition, acquisition.stage == .pickup {
            // Record provenance at the definition, before package hooks
            // can reassign or shadow either selector.
            if selector == .control(acquisition.selectedKey) {
                try rememberExecutedBodyFontCache(acquisition.selectedKey, font: font)
            } else if let correction = acquisition.opticalSizeCorrection,
                      selector == .control(correction.key),
                      state.nativeNFSSFontCaches.contains(.control(acquisition.request.key)) {
                guard font == correction.font else { throw fail("Changed EC optical-size correction") }
                try rememberExecutedBodyFontCache(correction.key, font: font)
                nfssBodyAcquisition?.opticalSizeCorrection = nil
            }
        }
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
        nfssFonts.record(font)
        try checkPhysicalFontPolicyDuringSubstitution(font)
        if global { for i in saved.indices { select(in: &saved[i]) } }
        emit(.fontFace(face))
        emit(.fontSelection(sizeSP: font.size, baselineSP: state.dimensions["baselineskip", default: 0]))
    }
}
