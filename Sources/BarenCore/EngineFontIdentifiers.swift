// TeX addresses font_id_base by physical instance. A later \font assignment
// changes the name printed even by a saved token, but not its identity or the
// font selected on execution. Neither loaded names nor instances are scoped.
struct FontIdentifiers {
    static let initial = FontInstance(name: "cmr10", size: 655360)
    var names = [initial: "OT1/cmr/m/n/10"]
    var loaded = Set(["OT1/cmr/m/n/10"])

    static let stockExtensionFace = "OMX/cmex/m/n"
    static let stockExtensionFont = FontInstance(name: "cmex10", size: 655_360)
    // preload.ltx supplies /10 before any installation. Other keys are
    // proven only by a completed compact family-3 installation.
    private var compactStockExtensionSelectors: Set<String> = [stockExtensionFace + "/10"]

    mutating func noteCompactStockExtensionSelector(_ name: String) {
        compactStockExtensionSelectors.insert(name)
    }

    func knowsCompactStockExtensionSelector(_ name: String) -> Bool {
        compactStockExtensionSelectors.contains(name)
    }

    // Native math installation is global, but it does not publish every
    // NFSS control sequence. Remember possible hits without manufacturing
    // selector meanings. At saturation only an independently proven body
    // cache can justify interpreting a changed pickup.
    private var mathRomanSelectors: Set<String>? = []

    mutating func noteMathRomanSelector(_ key: String) {
        if mathRomanSelectors?.count == 4096 { mathRomanSelectors = nil }
        // Reinstalling an existing selector need not copy the staged set.
        if mathRomanSelectors?.contains(key) == false { mathRomanSelectors?.insert(key) }
    }

    func mayHaveMathRomanSelector(_ key: String) -> Bool {
        mathRomanSelectors?.contains(key) ?? true
    }

    func printed(_ symbol: TeXSymbol) -> TeXSymbol {
        guard case .fontIdentifier(_, let font?) = symbol, let name = names[font] else { return symbol }
        return .fontIdentifier(name, font)
    }
}

extension BarenFontFace {
    // The compact OT1 path chooses these faces without executing an .fd.
    // Declared faces obtain their names in the loader, after substitution.
    var stockNFSSDescriptor: String? {
        switch self {
        case .regular: return "OT1/cmr/m/n"
        case .bold: return "OT1/cmr/bx/n"
        case .italic: return "OT1/cmr/m/it"
        case .slanted: return "OT1/cmr/m/sl"
        case .smallCaps: return "OT1/cmr/m/sc"
        case .sans: return "OT1/cmss/m/n"
        default: return nil
        }
    }
}

extension EngineJob {
    func registerFontIdentifier(_ font: FontInstance, named name: String, explicit: Bool = false) throws {
        try registerFontIdentifier(font, named: name, explicit: explicit, in: &fontIdentifiers)
    }

    private func registerFontIdentifier(_ font: FontInstance, named name: String, explicit: Bool = false,
                                        in table: inout FontIdentifiers) throws {
        if !explicit {
            guard !table.loaded.contains(name) else { return }
            guard table.loaded.count < 4096 else { throw fail("NFSS font identifier limit exceeded") }
        }
        guard table.names[font] != nil || table.names.count < 4096 else {
            throw fail("Physical font identifier limit exceeded")
        }
        // A rejected physical instance must not look like a cache hit on retry.
        if !explicit { table.loaded.insert(name) }
        table.names[font] = name
    }

    // NFSS loads all three sizes while installing the family, before
    // every@math@size. Reading a register later must be side-effect free.
    func registerMathFontIdentifiers(_ layout: MathLayout, parameters: MathParameters, only: Int? = nil) throws {
        guard fontProfile == .computerModern, engineProfile.usesPDFTeXPrimitives else { return }
        // A real .fd can execute commands. Read it before taking a
        // snapshot so any completed assignments survive registration.
        if parameters.usesComputerModern {
            for index in 4...15 where only == nil || index == only {
                guard let face = parameters.familyFaces[index],
                      let family = RegisterSymbolFamily(face: face) else { continue }
                try readLatinFontFamily(family.encoding, family.rawValue)
            }
        }
        // Publish names and selector hints only after all requested
        // families and sizes have resolved within both limits.
        var staged = fontIdentifiers
        for family in 0...15 where only == nil || only == family {
            guard let face = parameters.familyFaces[family] ?? Self.defaultSymbolFaces[family] else { continue }
            for style in [MathStyle.text, .script, .scriptscript] {
                if face == "OT1/cmr/m/n" || face == "OT1/cmr/bx/n" {
                    // An optical substitution can install both the nominal
                    // key (e.g. 7.5) and its target (7) in the original.
                    let requested = layout.requestedSize(style), resolved = layout.size(style)
                    staged.noteMathRomanSelector(face + "/" + nfssSizeString(requested))
                    if requested != resolved {
                        staged.noteMathRomanSelector(face + "/" + nfssSizeString(resolved))
                    }
                }
                // The .fd loader already recorded declared selectors, including
                // substitution targets. The compact math path uses the same
                // resolved instances as mathFamilySelection.
                guard parameters.declaredFonts[face] == nil else { continue }
                let physical = try inspectedMathFont(layout, family: family, face: face, style: style)
                let font = FontInstance(name: physical.name, size: physical.size)
                let size = face == FontIdentifiers.stockExtensionFace ? layout.requestedSize(style) : physical.size
                let selector = face + "/" + nfssSizeString(size)
                try registerFontIdentifier(font, named: selector, in: &staged)
                if family == 3, face == FontIdentifiers.stockExtensionFace, font == FontIdentifiers.stockExtensionFont,
                   getMeaning(controlToken(selector)) == nil {
                    staged.noteCompactStockExtensionSelector(selector)
                }
            }
        }
        fontIdentifiers = staged
    }

    func fontIdentifierToken(_ font: FontInstance, at point: SourcePoint) throws -> TeXToken {
        guard fontIdentifiers.names[font] != nil else {
            throw fail("No supported identifier for the selected text font", at: point)
        }
        // Keep the symbol stable across subsequent selector assignments.
        return TeXToken(symbol: .fontIdentifier(font.name, font), point: point)
    }
}
