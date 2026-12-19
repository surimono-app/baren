// LaTeX-derived declarations are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    enum RegisterSymbolFamily: String {
        case lasy, rsfs, txmi

        var encoding: String { self == .txmi ? "OML" : "U" }

        // The compact font inventory does not store the adjustment macro
        // for these two descriptors. Pickup callbacks can still change it.
        var skewedSizeRule: String? {
            switch self {
            case .rsfs: return "<5><6>rsfs5<7>rsfs7<8><9><10><10.95><12><14.4><17.28><20.74><24.88>rsfs10"
            case .txmi: return "<->txmi"
            case .lasy: return nil
            }
        }

        init?(face: String) {
            switch face {
            case "U/lasy/m/n", "U/lasy/b/n": self = .lasy
            case "U/rsfs/m/n": self = .rsfs
            case "OML/txmi/m/it": self = .txmi
            default: return nil
            }
        }
    }

    // NFSS installs the three registers even for an unused symbol family.
    // Only the register and dimension paths can consume an external metric.
    // Actual math layout must still obtain a drawable font from MathLayout.
    func inspectedMathFont(_ layout: MathLayout, family: Int, face: String, style: MathStyle) throws -> MathFont {
        guard (4...15).contains(family), layout.parameters.usesComputerModern,
              engineProfile.usesPDFTeXPrimitives, let symbol = RegisterSymbolFamily(face: face) else {
            return try layout.font(family: family, style: style)
        }
        if let spec = symbol.skewedSizeRule {
            // The .fd uses ignored spaces under NFSS catcodes. Only the
            // literal, original skew setup can supply the register value.
            let skew = controlToken("skewchar"), font = controlToken("font")
            let setup = [skew, font] + symbolList("127", point)
            guard isOriginalPrimitive(skew), isOriginalPrimitive(font),
                  matchesFontMacro(symbol.encoding + "+" + symbol.rawValue, body: setup),
                  matchesPlainFontShape(face, specification: spec) else {
                throw fail("Unsupported math register font declaration: " + face)
            }
            let (rule, size) = try nfssSizeRule(spec, at: layout.requestedSize(style), descriptor: face)
            let name = String(rule)
            return try MathFont(name: name, metrics: definitionMetrics(name), size: size)
        }
        let large = "<10><10.95><12><14.4><17.28><20.74><24.88>"
        let medium = "<5><6><7><8><9>gen*lasy" + large + "lasy10"
        let bold = "<-10>ssub*lasy/m/n" + large + "lasyb10"
        let requested = layout.requestedSize(style)
        guard matchesFontMacro("U+lasy", body: []) else { throw fail("Unsupported LASY family setup") }
        func select(_ descriptor: String) throws -> (Substring, Int64) {
            let spec = descriptor == "U/lasy/m/n" ? medium : bold
            guard matchesPlainFontShape(descriptor, specification: spec) else {
                throw fail("Unsupported LASY font declaration: " + descriptor)
            }
            return try nfssSizeRule(spec, at: requested, descriptor: descriptor)
        }
        var (rule, size) = try select(face)
        if rule == "ssub*lasy/m/n" { (rule, size) = try select("U/lasy/m/n") }
        let name = rule == "gen*lasy" ? "lasy" + String(size / 65536) : String(rule)
        return try MathFont(name: name, metrics: definitionMetrics(name), size: size)
    }
}
