// LaTeX-derived declarations are adapted for Baren and remain under LPPL-1.3c-or-later.
// See Notices/LaTeX-command-format.md for original sources, changes, and maintenance.
extension EngineJob {
    static func isLaTeXSymbolFace(_ face: String) -> Bool {
        face == "U/lasy/m/n" || face == "U/lasy/b/n"
    }

    // NFSS installs the three registers even for an unused symbol family.
    // Only the register and dimension paths can consume an external metric.
    // Actual math layout must still obtain a drawable font from MathLayout.
    func inspectedMathFont(_ layout: MathLayout, family: Int, face: String, style: MathStyle) throws -> MathFont {
        guard (4...15).contains(family), layout.parameters.usesComputerModern,
              engineProfile.usesPDFTeXPrimitives, Self.isLaTeXSymbolFace(face) else {
            return try layout.font(family: family, style: style)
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
