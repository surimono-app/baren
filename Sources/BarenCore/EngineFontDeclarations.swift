// LaTeX-derived parts of this file are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.

// NFSS declarations are globally visible control sequences. A shape expands
// to a size-specification control, whose replacement is the adjustment code.
// Registering a shape does not load its TFM or select a font.
extension EngineJob {
    static let formatEncodings = ["OT1", "T1", "TS1", "U", "OML", "OMS", "OMX"]

    // The standard format preloads this shape. A document class can replace
    // its discrete sizes or its physical font with DeclareFontShape.
    private static let preloadedTextShapes = [
        "OT1/cmss/m/sl": "<5><6><7><8>cmssi8<9>cmssi9<10><10.95>cmssi10<12><14.4>cmssi12<17.28><20.74><24.88>cmssi17",
        "OT1/cmss/m/it": "<->ssub*cmss/m/sl",
        "OT1/cmss/sbc/n": "<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88>cmssdc10",
        "OT1/cmss/bx/n": boldSansSpecification,
        "OT1/cmr/bx/it": "<5><6><7><8><9><10><10.95><12><14.4><17.28><20.74><24.88>cmbxti10"
    ]

    func textShapeSpecification(_ descriptor: String) -> String? {
        fontDeclarations.specification(for: descriptor) ?? Self.preloadedTextShapes[descriptor]
    }

    // \DeclareFontShape defines a shared macro named by the size rule.
    // A second shape (even in an unmapped family) or a local definition can
    // change that macro. Check its live meaning only on a fresh selection.
    func hasFontShapeAdjustment(_ descriptor: String, fallback: String? = nil) -> Bool {
        let declared = fontDeclarations.specification(for: descriptor)
        guard let spec = declared ?? Self.preloadedTextShapes[descriptor] ??
                Self.preloadedRomanAcquisitionShapes[descriptor] ?? fallback else { return false }
        guard let meaning = getMeaning(controlToken(spec)) else {
            // The compact fallback table can lack a corresponding TeX macro.
            return declared != nil
        }
        guard case .macro(let macro) = meaning, macro.prefix.isEmpty, macro.delimiters.isEmpty,
              macro.optionalFirst == nil, macro.documentArguments == nil, !macro.isOuter else { return true }
        return !macro.body.isEmpty
    }

    func matchesFontMacro(_ name: String, body: [TeXToken]) -> Bool {
        let token = controlToken(name)
        let expected = TeXMeaning.macro(TeXMacro(prefix: [], delimiters: [], body: body, optionalFirst: nil))
        return sameMeaning(getMeaning(token), expected, leftSymbol: token.symbol, rightSymbol: token.symbol)
    }

    // A direct body pickup requires both links of the declaration to have
    // their expected meanings, including the empty adjustment program.
    func matchesPlainFontShape(_ descriptor: String, specification: String) -> Bool {
        matchesFontMacro(descriptor, body: [controlToken(specification)]) &&
            matchesFontMacro(specification, body: [])
    }

    func declareTextCommand(_ declaration: String) throws {
        guard !document else { throw fail(declaration + " can be used only in the preamble") }
        let target = TeXSymbol.control(try register(argument()))
        let encoding = declaration.hasSuffix("Default") ? "?" : try textArg()
        let escape = (0...255).contains(state.escapeCharacter) ? String(Unicode.Scalar(state.escapeCharacter)!) : ""
        let spelling = escape + target.name!
        let implementation = TeXSymbol.control(encoding + spelling)
        if declaration == "DeclareTextSymbol" {
            let slot = try scanArgument(argument()) { try eightBitCharacterCode() }
            assign(implementation, .characterConstant(slot), global: false)
        } else {
            let macro = try commandBody(isLong: true)
            if !declaration.hasPrefix("Provide") || availableForDefinition(implementation) {
                assign(implementation, commandMeaning(macro, target: implementation, global: false), global: false)
            }
        }
        // The compact format keeps stock accents as primitives until their
        // first encoding declaration. Preserve that OT1 implementation before
        // another encoding replaces the public dispatcher. This must stay out
        // of @changed@cmd: an extra conditional there changes an uncached
        // argument-taking default command's token consumption inside edef.
        let stockOT1 = TeXSymbol.control("OT1" + spelling)
        if availableForDefinition(stockOT1),
           let stock = getMeaning(controlToken("baren@stock@OT1\\" + target.name!)) {
            assign(stockOT1, stock, global: false)
        }
        let wrapper = [controlToken(encoding + "-cmd"), TeXToken(symbol: target, point: point),
                       TeXToken(symbol: implementation, point: point)]
        setTokenMacro(target.name!, wrapper)
    }

    func declareFontEncoding() throws {
        guard !document else { throw fail("DeclareFontEncoding can be used only in the preamble") }
        let nameTokens = try argument()
        let name = try textValue(nameTokens), text = try argument(), math = try argument()
        if availableForDefinition(.control("T@" + name)) {
            assign(.control(name + "-cmd"), getMeaning(controlToken("@changed@cmd")) ?? .undefined, global: false)
            try push([controlToken("baren@addencoding"), TeXToken(symbol: .character("{", 1), point: point)]
                      + nameTokens + [TeXToken(symbol: .character("}", 2), point: point)])
        }
        setTokenMacro("T@" + name, text, global: true)
        setTokenMacro("M@" + name, [controlToken("default@M")] + math, global: true)
        setTokenMacro("LastDeclaredEncoding", symbolList(name, point), global: true)
    }

    private static func tracksPhysicalFamily(_ family: String, encoding: String) -> Bool {
        hasDeclaredFontFamily(family) || family == "ztmcm" ||
            (["OT1", "T1"].contains(encoding) && isStockTextFamily(family)) ||
            isStockMathFamily(encoding: encoding, family: family)
    }

    // A document may give a bundled OT1 face its own NFSS family
    // name. Only an unmodified direct size rule is sufficient evidence
    // for the physical font. Leave setup, substitutions, and unknown
    // designs to their existing paths.
    func directOT1MathShape(_ descriptor: String) throws -> String? {
        let fields = descriptor.split(separator: "/", omittingEmptySubsequences: false)
        guard fields.count == 4, fields[0] == "OT1", !fields.contains(""),
              !Self.tracksPhysicalFamily(String(fields[1]), encoding: "OT1"),
              matchesFontMacro("OT1+" + fields[1], body: []),
              case .macro(let shape)? = getMeaning(controlToken(descriptor)),
              shape.body.count == 1, let spec = shape.body[0].symbol.name,
              spec.hasPrefix("<->cm"), matchesPlainFontShape(descriptor, specification: spec),
              try StockTextFace.catalog.get()[String(spec.dropFirst(3))] != nil else { return nil }
        return spec
    }

    func declareFontFamily() throws {
        let encoding = try textArg(), family = try textArg(), setup = try argument()
        try validateBody(setup, parameters: 0)
        guard !availableForDefinition(.control("T@" + encoding)) else { throw fail("Unknown font encoding: " + encoding) }
        if Self.tracksPhysicalFamily(family, encoding: encoding) {
            let key = encoding + "+" + family
            if selectedLatinFonts.headingPreview != nil, key == "T1+cmr", !setup.isEmpty {
                throw fail("Unsupported family change after EC heading preview")
            }
            fontDeclarations.declareFamily(key, setup: setup)
        }
        setTokenMacro(encoding + "+" + family, setup, global: true)
    }

    func nfssCatcodes() {
        for scalar in " \t\r".unicodeScalars { state.categories[scalar] = 9 }
        for scalar in "<>*.-/[]`'\"".unicodeScalars { state.categories[scalar] = 12 }
        for scalar in "\\{}#^%".unicodeScalars { state.categories[scalar] = baseCategory(scalar) }
        state.categories["@"] = 11
    }

    func declareFontShape() throws {
        let categories = state.categories
        defer { state.categories = categories }
        nfssCatcodes()
        let encoding = try textArg(), family = try textArg(), series = try normalizedSeries(textArg()), shape = try textArg()
        let spec = try textArg()
        let adjust = try argument()
        guard !availableForDefinition(.control(encoding + "+" + family)) else { throw fail("Unknown font family: " + encoding + "+" + family) }
        let descriptor = [encoding, family, series, shape].joined(separator: "/")
        // Layout already holds this face, but no selector was installed.
        // The size-rule macro is shared even across unrelated families.
        if let preview = selectedLatinFonts.headingPreview {
            let rule = NFSSBodyFontRequest.DeclaredFace.ec(.slanted).sizeRule
            if (descriptor == preview.descriptor && spec != rule) || (spec == rule && !adjust.isEmpty) {
                throw fail("Unsupported shape change after EC heading preview")
            }
        }
        if Self.tracksPhysicalFamily(family, encoding: encoding) {
            fontDeclarations.declare(descriptor, specification: spec)
        }
        setTokenMacro(descriptor, [controlToken(spec)], global: true)
        setTokenMacro(spec, adjust, global: true)
    }

    func normalizedSeries(_ series: String) -> String {
        let redundantMedium = ["ulm","elm","lm","slm","mm","sbm","bm","ebm","ubm",
                               "muc","mec","mc","msc","msx","mx","mex","mux"]
        if series == "mm" { return "" }
        guard redundantMedium.contains(series), let index = series.firstIndex(of: "m") else { return series }
        var normalized = series
        normalized.remove(at: index)
        return normalized
    }

    func requestFontField(_ field: String) throws {
        try checkPackedRobustFontAdapter("font" + field)
        let raw = try argument()
        if field == "series", try deferBodySeriesRequest(raw) { return }
        if field == "shape", try deferBodyShapeRequest(raw) { return }
        if field == "shape" { try checkBodyShapeMergeHelpers() }
        let tokens = try expandList(raw, use: field == "family" ? .macroReplacement : .ordinary)
        if field == "family" {
            // fontfamily performs an edef, without loading a face yet. A
            // noexpand/protected control can be defined before selectfont.
            try validateBody(tokens, parameters: 0)
            try setTextField(field, tokens: tokens)
            return
        }
        let value = try expandedFontFieldText(tokens)
        if field == "encoding", engineProfile.isJapanese, pageProfileActive, engineProfile.isKanjiEncoding(value) {
            requestKanjiField(field, value: value)
            return
        }
        if field == "encoding", availableForDefinition(.control("T@" + value)) { throw fail("Unknown font encoding: " + value) }
        var body = tokens
        // LaTeX's redundant-medium matcher is token-delimited: only the
        // format's letter-category series spellings match its lookup list.
        if field == "series", tokens.allSatisfy({ $0.symbol.category == 11 }),
           normalizedSeries(value) != value {
            if value == "mm" { body = [] }
            else if let index = body.firstIndex(where: { $0.symbol == .character("m", 11) }) {
                body.remove(at: index)
            }
        }
        try setTextField(field, tokens: body)
    }

    private func expandedFontFieldText(_ tokens: [TeXToken]) throws -> String {
        // The request has already been expanded once. Calling textValue here
        // would expand a noexpand token a second time, changing the existing
        // encoding/series/shape scanner's accepted boundary and side effects.
        var value = ""
        for token in tokens {
            if let literal = token.symbol.literal, let category = token.symbol.category,
               [10, 11, 12].contains(category) || category >= 16 {
                value += literal
            } else if case .control(let name) = token.symbol,
                      ["%", "#", "$", "_", "&", "{", "}", " "].contains(name) {
                value += name
            } else if token.symbol.category != 1 && token.symbol.category != 2 {
                throw fail("Expected text, found " + token.symbol.notation)
            }
        }
        return value
    }

    func loadFontShape() throws {
        let encoding = try textValue([controlToken("f@encoding")])
        let family = try textValue([controlToken("f@family")])
        let key = encoding + "+" + family
        guard availableForDefinition(.control(key)) else { return }
        setTokenMacro(key, [], global: true)
        nfssCatcodes()
        let filename = (encoding + family + ".fd").lowercased()
        if try virtualSource(filename) != nil { try readFile(filename, makeAtLetter: true) }
    }

    func selectRequestedFace() throws {
        guard state.font.explicitFields ||
              state.font.pending && (state.font.face.hasDeclaredSize || fontDeclarations.hasShapes) else { return }
        let encoding = try textValue([controlToken("f@encoding")])
        let family = try textValue([controlToken("f@family")])
        let series = try textValue([controlToken("f@series")])
        let shape = try textValue([controlToken("f@shape")])
        let descriptor = [encoding, family, series, shape].joined(separator: "/")
        let stockT1 = encoding == "T1" && Self.isStockTextFamily(family)
        if Self.hasDeclaredFontFamily(family) || (fontProfile == .computerModern &&
            (stockT1 || textShapeSpecification(descriptor) != nil)) {
            let encodingSupported = descriptor == "OMS/txsy/m/n" ||
                encoding == "OT1" && !["msa", "eur", "ppl", TXTextRing.font, FontAwesomeFree.family].contains(family) ||
                encoding == "T1" && (["ptm", "ppl", "pcr", "phv"].contains(family) || Self.isStockTextFamily(family) ||
                    NewTXFonts.declarations[family]?["T1"] != nil) ||
                encoding == "U" && ["msa", "eur", FontAwesomeFree.family].contains(family)
            guard fontProfile == .computerModern, encodingSupported else {
                var diagnostic = fail("Font family " + family + " requires a supported stock text encoding")
                // Family loading executes the .fd file in the selected profile.
                // A retry must still resolve and validate the actual shape.
                if fontProfile == .bundled, encodingSupported { diagnostic.requirement = .stockTextFont }
                throw diagnostic
            }
            // A later cache hit cannot prove which program ran on acquisition.
            let japaneseAcquisition = engineProfile.isJapanese &&
                selectedLatinFonts[NFSSSelectionKey(descriptor: descriptor, size: state.font.sizeSP)] == nil
            let physical = try latinPhysicalFont(descriptor, at: state.font.sizeSP)
            if !Self.isStockTextFamily(family), !NewTXFonts.text.contains(physical.name),
               physical.sizeSP != state.font.sizeSP { throw fail("Fixed-size NFSS text is unsupported") }
            state.font.declaredSizeSP = physical.sizeSP
            let face = try declaredTextFace(physical.name, family: family, encoding: encoding)
            if state.font.face != face || state.dimensions["fontsize"] != physical.sizeSP {
                state.font.pending = true
            }
            let instance = FontInstance(name: physical.name, size: physical.sizeSP)
            let mayHyphenate = (0...255).contains(fontHyphenCharacters[instance, default: physical.hyphen])
            if emittedFontHyphenation[face, default: true] != mayHyphenate {
                emit(.fontHyphenation(face, allowed: mayHyphenate))
                emittedFontHyphenation[face] = mayHyphenate
            }
            chooseFontFace(face)
            state.font.explicitFields = false
            if japaneseAcquisition { try checkJapaneseFontSelection(instance) }
            return
        }
        if state.font.face.hasDeclaredSize { state.font.pending = true }
        let stockSans = encoding == "OT1" && family == "cmss" && series == "m" && shape == "n"
        if fontProfile == .computerModern, stockSans {
            chooseFontFace(.sans)
            state.font.explicitFields = false
            return
        }
        guard encoding == "OT1", family == "cmr", ["m","b","bx"].contains(series),
              !(fontProfile == .computerModern && series == "b"),
              shape == "n" || (series == "m" && ["sl","sc","it"].contains(shape)) else {
            var diagnostic = fail("Rendering this NFSS face requires an unavailable font: " + descriptor)
            // A host may try the stock selector. It must still run the normal
            // NFSS loader and validate the font file, shape and size.
            if fontProfile == .bundled, stockSans ||
                (stockT1 && NFSSBodyFontRequest.DeclaredFace([encoding, family, series, shape]) != nil) {
                diagnostic.requirement = .stockTextFont
            }
            throw diagnostic
        }
        switch shape {
        case "it": chooseFontFace(.italic)
        case "sc": chooseFontFace(.smallCaps)
        case "sl": chooseFontFace(.slanted)
        default: chooseFontFace(series == "m" ? .regular : .bold)
        }
        state.font.explicitFields = false
    }
}
