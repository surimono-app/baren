/// Physical fonts seen by the job and the NFSS body selectors proven
/// to refer to them. A child job inherits the current values by copy.
/// Local selector validity stays on TeXState's save stack.
struct NFSSFontInventory {
    static let bodyLimit = 4096
    private(set) var body: [String: FontInstance] = [:]
    private(set) var physical: Set<FontInstance> = []
    // Legacy declarations may be used only for inspection (e.g. a
    // line-number font in a disabled review mode). A TFM proves sizes
    // and character widths, never the availability of printable glyphs.
    static let metricPaths = [
        "phvb.tfm": "fonts/tfm/adobe/helvetic/phvb.tfm",
        "ptmb.tfm": "fonts/tfm/adobe/times/ptmb.tfm"
    ]
    var externalMetrics: [String: (metrics: TeXFontMetrics, input: ResolvedInput)] = [:]
    private(set) var bodyHyphenation: [String: Bool] = [:]

    func canRegister(_ name: String) -> Bool {
        body.count < Self.bodyLimit || body[name] != nil
    }

    // Silent substitution can install both the requested and target
    // selectors. Existing keys consume no additional slots.
    func canRegister(_ names: Set<String>) -> Bool {
        names.filter { body[$0] == nil }.count <= Self.bodyLimit - body.count
    }

    mutating func register(_ font: FontInstance, as name: String) -> Bool {
        guard canRegister(name) else { return false }
        body[name] = font
        return true
    }

    mutating func record(_ font: FontInstance) {
        physical.insert(font)
    }

    mutating func recordAcquisition(_ font: FontInstance, hyphen: Int) {
        record(font)
        bodyHyphenation[font.name] = (0...255).contains(hyphen)
    }

    mutating func retainHyphenation(for name: String) {
        bodyHyphenation[name] = true
    }

    /// A successful running head can load new physical fonts. Its local
    /// body selectors and acquisition policies belong to the child.
    mutating func includePhysicalFonts(from child: Self) {
        physical.formUnion(child.physical)
    }
}
