// Metadata for declared physical faces. A declaration remains a TeX macro
// even when this engine has no physical mapping for its family. Already
// selected fonts survive a redeclaration in NFSSPhysicalSelections.
struct NFSSFontDeclarations {
    // An explicitly empty setup suppresses the fallback to the kernel.
    private(set) var familySetup: [String: [TeXToken]] = [:]
    private var shapes: [String: String] = [:]

    var hasShapes: Bool { !shapes.isEmpty }

    func specification(for descriptor: String) -> String? { shapes[descriptor] }

    mutating func declareFamily(_ key: String, setup: [TeXToken]) {
        familySetup[key] = setup
    }

    mutating func declare(_ descriptor: String, specification: String) {
        shapes[descriptor] = specification
    }
}
