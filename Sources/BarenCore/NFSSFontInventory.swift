/// Native output can request a size for the first time. NFSS may
/// explicitly initialize its hyphen slot to the existing default of 45.
/// Retain that acquisition; no old instance may change its policy.
struct OutputFontHyphenation {
    let physical: Set<FontInstance>
    let slots: [FontInstance: Int]

    func preserves(_ before: Self) -> Bool {
        if slots == before.slots { return true }
        guard before.slots.allSatisfy({ slots[$0.key] == $0.value }) else { return false }
        return slots.allSatisfy { font, slot in
            before.slots[font] != nil ||
                (slot == 45 && !before.physical.contains(font) && physical.contains(font))
        }
    }
}

extension EngineJob {
    var outputFontHyphenation: OutputFontHyphenation {
        OutputFontHyphenation(physical: nfssFonts.physical, slots: fontHyphenCharacters)
    }
}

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
    static let lasyNames: Set<String> = ["lasy5", "lasy6", "lasy7", "lasy8", "lasy9", "lasy10", "lasyb10"]
    static let rsfsNames: Set<String> = ["rsfs5", "rsfs7", "rsfs10"]
    static let metricPaths: [String: String] = {
        var paths = ["txmi.tfm": "fonts/tfm/public/txfonts/txmi.tfm",
                     "phvb.tfm": "fonts/tfm/adobe/helvetic/phvb.tfm",
                     "ptmb.tfm": "fonts/tfm/adobe/times/ptmb.tfm"]
        for name in lasyNames {
            paths[name + ".tfm"] = "fonts/tfm/public/latex-fonts/" + name + ".tfm"
        }
        for name in rsfsNames {
            paths[name + ".tfm"] = "fonts/tfm/public/rsfs/" + name + ".tfm"
        }
        return paths
    }()
    var externalMetrics: [String: (metrics: TeXFontMetrics, input: ResolvedInput, face: DvipsTextFace?)] = [:]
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
