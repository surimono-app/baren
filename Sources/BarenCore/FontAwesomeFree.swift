// Circle from the U encoding of Font Awesome 5 Free. See Notices/FontAwesome5.md.
// Searchable text describes the shape. DVI always uses the external font slot.
enum FontAwesomeFree {
    static let family = "fontawesomefree0"
    static let regular = "fa5free0regular"
    static let solid = "fa5free0solid"
    static let names: Set<String> = [regular, solid]
    static let circle: UInt8 = 187
    static let sources = [
        (regular, PackageResources.BarenFACircleRegular_bin),
        (solid, PackageResources.BarenFACircleSolid_bin)
    ]

    static func displayAsset(_ name: String) -> String? {
        switch name {
        case regular: return "BarenFACircleRegular"
        case solid: return "BarenFACircleSolid"
        default: return nil
        }
    }
}

extension EngineJob {
    func writeIconSlot(_ code: Int, at point: SourcePoint) throws -> Bool {
        guard !state.font.isNull, case .computerModern(let name) = state.font.face,
              FontAwesomeFree.names.contains(name) else { return false }
        guard code == Int(FontAwesomeFree.circle) else {
            throw fail("Unavailable Font Awesome text slot: " + String(code), at: point)
        }
        let text = name == FontAwesomeFree.regular ? "○" : "●"
        try writeEncodedSymbol(EncodedTextSymbol(slot: FontAwesomeFree.circle, text: text, encoding: .icon), at: point)
        return true
    }
}
