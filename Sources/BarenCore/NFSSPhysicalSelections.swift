// The NFSS selector is the requested face and size, even when a size rule
// changes the physical font. Retain hits across subsequent shape declarations.
// Eviction would change later font choices. Only the running-head child
// typesets text. The other children read glue, separators, or the final aux
// pass, which rejects typeset material.
struct NFSSPhysicalSelections {
    private static let limit = 4096
    private var fonts: [NFSSSelectionKey: NFSSPhysicalFont] = [:]
    // The page style asks for one slanted face at the document's normal
    // size. Measuring it is not a TeX font selection.
    var headingPreview: NFSSSelectionKey?

    subscript(key: NFSSSelectionKey) -> NFSSPhysicalFont? { fonts[key] }

    fileprivate mutating func store(_ font: NFSSPhysicalFont, for key: NFSSSelectionKey) -> Bool {
        guard fonts.count < Self.limit || fonts[key] != nil else { return false }
        fonts[key] = font
        if headingPreview == key { headingPreview = nil }
        return true
    }
}

extension EngineJob {
    func retainDeclaredPickupSelection(_ font: FontInstance, for request: NFSSBodyFontRequest) throws {
        guard let face = request.declaredFace else { throw fail("Missing declared T1 pickup face") }
        let key = request.physicalKey
        let expected = NFSSPhysicalFont(name: font.name, sizeSP: font.size, hyphen: face.hyphen, skew: nil)
        if let cached = selectedLatinFonts[key] {
            guard cached == expected else { throw fail("Unsupported declared T1 \(face.family) pickup font cache") }
        } else {
            try cacheLatinFont(expected, for: key)
        }
    }

    // A new substitution can re-extract an existing target, even at the
    // limit. Callers that require an unchanged hit check it before storing.
    func cacheLatinFont(_ font: NFSSPhysicalFont, for key: NFSSSelectionKey) throws {
        guard selectedLatinFonts.store(font, for: key) else {
            throw fail("NFSS font instance limit exceeded")
        }
    }
}
