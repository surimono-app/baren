// TeX addresses font_id_base by physical instance. A later \font assignment
// changes the name printed even by a saved token, but not its identity or the
// font selected on execution. Neither loaded names nor instances are scoped.
struct FontIdentifiers {
    static let initial = FontInstance(name: "cmr10", size: 655360)
    var names = [initial: "OT1/cmr/m/n/10"]
    var loaded = Set(["OT1/cmr/m/n/10"])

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
        if !explicit {
            guard !fontIdentifiers.loaded.contains(name) else { return }
            guard fontIdentifiers.loaded.count < 4096 else { throw fail("NFSS font identifier limit exceeded") }
            fontIdentifiers.loaded.insert(name)
        }
        guard fontIdentifiers.names[font] != nil || fontIdentifiers.names.count < 4096 else {
            throw fail("Physical font identifier limit exceeded")
        }
        fontIdentifiers.names[font] = name
    }

    func fontIdentifierToken(_ font: FontInstance, at point: SourcePoint) throws -> TeXToken {
        guard fontIdentifiers.names[font] != nil else {
            throw fail("No supported identifier for the selected text font", at: point)
        }
        // Keep the symbol stable across subsequent selector assignments.
        return TeXToken(symbol: .fontIdentifier(font.name, font), point: point)
    }
}
